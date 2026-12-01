'use strict';
// Reads Debezium change events from Kafka. For each event: one JSON log line on stdout,
// and +1 on a Prometheus counter labelled by table and operation.

const http = require('node:http');
const client = require('prom-client');
const { Kafka, logLevel } = require('@confluentinc/kafka-javascript').KafkaJS;

const BROKERS = (process.env.KAFKA_BROKERS || 'kafka:9092').split(',');
const GROUP_ID = process.env.KAFKA_GROUP_ID || 'cdc-consumer';
const TOPIC_PATTERN = new RegExp(process.env.TOPIC_PATTERN || '^cdc\\.shop\\..*');
const METRICS_PORT = Number(process.env.METRICS_PORT || 65530);

// Debezium's op codes → the names we log and count.
const OPERATIONS = { c: 'insert', u: 'update', d: 'delete', r: 'snapshot' };

// One single-line JSON object per log entry (Principle V).
function log(level, msg, fields = {}) {
  process.stdout.write(JSON.stringify({ time: new Date().toISOString(), level, msg, ...fields }) + '\n');
}

const cdcEvents = new client.Counter({
  name: 'cdc_events_total',
  help: 'CDC events consumed, by source table and operation',
  labelNames: ['table', 'operation'],
});
client.collectDefaultMetrics(); // process CPU, memory, event-loop lag

// The first time a table is seen, create all four of its series at 0. Prometheus's increase()
// needs a series to exist before its first change, or that first change is not counted.
const seenTables = new Set();
function ensureSeries(table) {
  if (seenTables.has(table)) return;
  seenTables.add(table);
  for (const operation of Object.values(OPERATIONS)) cdcEvents.inc({ table, operation }, 0);
}

let ready = false;
http.createServer(async (req, res) => {
  if (req.url === '/metrics') {
    res.setHeader('Content-Type', client.register.contentType);
    res.end(await client.register.metrics());
  } else if (req.url === '/health') {
    res.statusCode = ready ? 200 : 503;
    res.end(ready ? 'ok' : 'starting');
  } else {
    res.statusCode = 404;
    res.end();
  }
}).listen(METRICS_PORT, () => log('info', 'metrics_listening', { port: METRICS_PORT }));

function handle({ topic, partition, message }) {
  // Debezium follows each delete with a tombstone: same key, null value. It is not a change.
  if (message.value === null) return;

  let event;
  try {
    event = JSON.parse(message.value.toString());
  } catch (err) {
    log('error', 'unparseable_message', { topic, offset: message.offset, error: err.message });
    return;
  }

  const operation = OPERATIONS[event.op];
  if (!operation) {
    log('warn', 'unknown_operation', { topic, op: event.op });
    return;
  }

  const table = event.source.table;
  ensureSeries(table);
  cdcEvents.inc({ table, operation });

  log('info', 'cdc_event', {
    table,
    operation,
    database: event.source.db,
    key: message.key ? JSON.parse(message.key.toString()) : null,
    changed_at: new Date(event.source.ts_ms).toISOString(),
    // Time from the database commit to this consumer processing it.
    latency_ms: Date.now() - event.source.ts_ms,
    before: event.before,
    after: event.after,
    kafka: { topic, partition, offset: message.offset },
  });
}

async function main() {
  const kafka = new Kafka({
    kafkaJS: { brokers: BROKERS, clientId: 'cdc-consumer', logLevel: logLevel.ERROR },
  });
  const consumer = kafka.consumer({
    kafkaJS: { groupId: GROUP_ID, fromBeginning: true },
    // Re-check for new topics every 10 s, so a table added later is picked up quickly.
    'topic.metadata.refresh.interval.ms': 10000,
  });

  // Create every known table's series at 0 before the first event, so Prometheus scrapes
  // the 0 and increase() counts the first change. Tables come from the existing topics.
  const admin = kafka.admin();
  await admin.connect();
  for (const topic of await admin.listTopics()) {
    if (TOPIC_PATTERN.test(topic)) ensureSeries(topic.split('.').pop());
  }
  await admin.disconnect();

  await consumer.connect();
  await consumer.subscribe({ topics: [TOPIC_PATTERN] });
  ready = true;
  log('info', 'consumer_started', { group: GROUP_ID, pattern: TOPIC_PATTERN.source });

  await consumer.run({ eachMessage: async (payload) => handle(payload) });

  const shutdown = async (signal) => {
    log('info', 'shutting_down', { signal });
    ready = false;
    await consumer.disconnect();
    process.exit(0);
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
}

main().catch((err) => {
  log('error', 'fatal', { error: err.message });
  process.exit(1);
});
