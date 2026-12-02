# Helfy CDC Ecosystem

Every insert, update and delete in a MySQL database is captured with Debezium, published to
Kafka, processed by a Node.js consumer, and shown in Grafana from two sources: the raw events
from Elasticsearch and per-operation counts from Prometheus.

## Run

    docker-compose up

`docker compose up` works the same. The first run downloads the images; after that the stack is
healthy in about a minute. A load generator starts making changes 30 seconds later, so the
dashboards fill on their own.

Requirements: Docker with Compose and about 6 GB of free memory. The host ports (3000, 3306,
8083, 9090, 9200, 2020, 24224, 65530) are set in `.env`; if one is already in use on your
machine, change it there.

To start again from empty: `docker compose down -v`, then `docker-compose up`.

## Where to look

| What | Where | Login |
|---|---|---|
| Grafana dashboard | http://localhost:3000 | opens anonymously; admin / `admin-local-only` to edit |
| Consumer metrics | http://localhost:65530/metrics | – |
| Prometheus | http://localhost:9090 | – |
| Elasticsearch | http://localhost:9200/cdc-events/_search | – |
| Kafka Connect | http://localhost:8083/connectors/mysql-cdc/status | – |
| MySQL | localhost:3306, database `shop` | default user `app` / `app-local-only` |

## Architecture

    MySQL 8.4 ──binlog──▶ Kafka Connect + Debezium ──▶ Kafka (topic per table: cdc.shop.<table>)
                                ▲                              │
                     connector-init (PUT, once)                ▼
                                                     Node.js consumer
                                       stdout (JSON) │                │ :65530/metrics
                          Docker fluentd driver      ▼                ▼
                                                Fluent Bit        Prometheus
                                                     ▼                │
                                               Elasticsearch          │
                                                     └──▶ Grafana ◀───┘

Every service has a healthcheck except Fluent Bit (see Limitations), and starts only after the
services it needs are healthy.

## Try it

Make changes yourself as the default user:

    docker compose exec mysql mysql -uapp -papp-local-only shop -e "
      INSERT INTO customers (name, email) VALUES ('Test', 'test@example.com');
      UPDATE orders SET status = 'shipped' WHERE id = 1;
      DELETE FROM customers WHERE email = 'test@example.com';"

To see only your own changes, stop the load generator: `docker compose stop loadgen`.

## Verify

    ./scripts/verify.sh

Inserts, updates and deletes one customer, then follows that row's id through every layer:
Kafka, the consumer's counters, Elasticsearch, Prometheus and Grafana. Prints PASS or FAIL
per layer and exits 1 if any check fails.

## How each requirement is met

| Requirement | Where |
|---|---|
| MySQL 8 in Docker, tables and default user on first start | `mysql/init/`; the default user comes from `MYSQL_USER` / `MYSQL_PASSWORD` in `.env` |
| Kafka in Docker | `kafka` service, KRaft mode, no ZooKeeper |
| Debezium on Kafka Connect, registered with no manual step | `connect` service; `connector-init` sends `connect/mysql-cdc.json` with an idempotent `PUT` |
| Consumer logs structured JSON | `consumer/src/index.js`, one JSON line per event |
| Prometheus counter by table and operation on :65530 | `cdc_events_total{table, operation}` |
| Elasticsearch, a log collector, Prometheus, Grafana | `elasticsearch`, `fluent-bit`, `prometheus`, `grafana` services |
| Provisioned dashboard: raw events from Elasticsearch | `grafana/dashboards/cdc.json`: table of recent events and a logs panel with each event's full before/after |
| Provisioned pie: last-hour changes by operation, from Prometheus | `sum by (operation) (increase(cdc_events_total{operation!="snapshot"}[1h]))` |
| One command | `docker-compose up` |

## Design decisions

The reasoning and the alternatives for each choice are in
[specs/001-cdc-pipeline/research.md](specs/001-cdc-pipeline/research.md). In short:

- **Kafka 4.3 in KRaft mode**, official image: ZooKeeper was removed in Kafka 4.0.
- **Debezium's own Connect image**: maintained by the Debezium project; Connect runs only the
  registered connector.
- **One-shot `connector-init` container with `PUT`**: a failed registration is visible, and
  restarts are safe.
- **JSON without embedded schemas**: readable while debugging, no Schema Registry needed.
- **`@confluentinc/kafka-javascript`**: maintained, with a kafkajs-style API.
- **Fluent Bit via Docker's fluentd logging driver**: lightweight, ships only the consumer's logs.
- **Elasticsearch 8.19**: the version the collector and Grafana integrations are most proven on.
- **Table-agnostic pipeline**: the connector captures the whole `shop` database and the consumer
  subscribes by pattern, so adding a table needs only SQL.
- **Snapshot reads are counted under `snapshot`** and left out of the pie: reading existing rows
  at startup is not a change.

The project's principles are in [.specify/memory/constitution.md](.specify/memory/constitution.md).

## Local-only shortcuts

This is a local demonstration. These choices would change in production:

| Here | In production |
|---|---|
| Passwords in a committed `.env` | A secret store (Vault, a cloud secret manager), nothing in git |
| Elasticsearch security off, no TLS anywhere | Authentication and TLS on Elasticsearch, Kafka and MySQL |
| Grafana anonymous viewer | SSO login |
| One Kafka broker, replication factor 1 | Three or more brokers, replication factor 3 |
| Single Elasticsearch node | A cluster with replicas, and an index template defining the mapping |

## Limitations

- **At-least-once delivery.** Offsets are committed every few seconds; if the consumer crashes
  between commits, those events are processed again and counted twice. A clean stop commits first.
- **Prometheus samples, it does not log.** A change made before a counter's first scrape is not
  visible to `increase()`. Elasticsearch holds the exact list; Prometheus holds the trend.
- **`latency_ms` has one-second precision**, because the MySQL binlog records whole seconds.
- **Fluent Bit has no healthcheck**: its image is distroless, with no shell to run one. Its health
  endpoint is at http://localhost:2020/api/v1/health. Nothing depends on it, because the logging
  driver is asynchronous.

## Debugging: looking inside Kafka

Kafka ships command-line tools in `/opt/kafka/bin` inside the `kafka` container.

List topics:

    docker compose exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list

Read a topic from the beginning (stops after 5 quiet seconds):

    docker compose exec kafka /opt/kafka/bin/kafka-console-consumer.sh \
      --bootstrap-server localhost:9092 --topic <topic> --from-beginning --timeout-ms 5000

Show consumer groups and how far each has read (its lag):

    docker compose exec kafka /opt/kafka/bin/kafka-consumer-groups.sh \
      --bootstrap-server localhost:9092 --describe --all-groups

## How this was built

Built with AI assistance (Claude Code with GitHub Spec Kit). The design decisions and their
reasoning are mine, recorded in `specs/001-cdc-pipeline/`; commits made with AI assistance are
marked as such.
