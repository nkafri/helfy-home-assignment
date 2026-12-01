# Research: CDC Pipeline Decisions

Each decision records what was chosen, why, and what else was considered.

## D1. How Kafka runs

**Decision**: Kafka in KRaft mode, single node acting as both broker and controller, using the
official `apache/kafka:4.3.2` image.

**Rationale**:
- ZooKeeper was removed in Kafka 4.0. KRaft keeps the cluster metadata (topics, brokers,
  partition leaders) inside Kafka itself, so there is one service fewer to run and explain.
- The official Apache image is plain upstream Kafka with nothing extra (Principle IV).
- 4.3.2 is a patch release of the previous minor line, so it has had fixes applied; 4.4.0 is a
  fresh minor release with no patch yet.
- One broker, replication factor 1: this is a local demonstration. Production would run at least
  three brokers with replication factor 3, so losing one broker loses no data.

**Alternatives considered**:
- ZooKeeper mode (`confluentinc/cp-kafka` 7.x + `cp-zookeeper`): matches older tutorials, but
  needs a second service and builds on a design Kafka has removed.
- Confluent image in KRaft mode (`confluentinc/cp-kafka`): same architecture as the choice, but a
  vendor build with packaging we do not need.

## D2. How Kafka Connect and Debezium run

**Decision**: The Debezium project's image, `quay.io/debezium/connect:3.7.1.Final`: Kafka Connect
with the Debezium connector plugins preinstalled.

**Rationale**:
- No build step: the image is built and tested by the Debezium project, and its documentation
  matches it.
- `3.7.1.Final` is the newest stable release (`.Final` = stable; 3.8 is still Alpha).
- Debezium publishes on quay.io; the Docker Hub `debezium/connect` images are no longer updated.
- The image also contains connectors we don't use (Postgres, MongoDB and others). Connect runs only
  the connectors that are registered, so they are inert files. The cost is image size and scanner
  surface, not extra running components, so Principle IV holds.

**Alternatives considered**:
- Our own image from `apache/kafka` plus only the MySQL plugin: smaller, and the same Kafka base
  as the broker, but it adds a Dockerfile to maintain and about 45 minutes of work for the same
  function. This is what we would do if image size or security scanning required it.
- Confluent's Connect image plus `confluent-hub install`: a vendor build, inconsistent with D1.

## D3. How the connector is registered

**Decision**: A one-shot `connector-init` container (`curlimages/curl`) waits until Kafka Connect
is healthy, then sends `PUT /connectors/mysql-cdc/config` with the connector JSON from the repo,
and exits.

**Rationale**:
- One job per container: Connect runs connectors, the init container registers. A failed
  registration shows as a failed container with its own logs.
- `PUT .../config` is idempotent: it creates the connector the first time and updates it after
  that, so restarts never fail with "already exists".
- Compose waits on Connect's healthcheck before running it (Principle III).

**Alternatives considered**:
- Custom entrypoint in the Connect container: no extra container, but it mixes two jobs and a
  failed registration hides inside a "healthy" container.
- Connect in standalone mode with the config as a file: no registration step, but it is not the
  production mode, and its offsets live in a local file instead of Kafka.
- `POST /connectors`: fails with 409 Conflict on every restart after the first.

## D4. Message format on Kafka

**Decision**: JSON with embedded schemas turned off (`JsonConverter`, `schemas.enable=false`),
keeping Debezium's full change event (`before`, `after`, `op`, `source`, `ts_ms`).

**Rationale**:
- Readable with the Kafka console tools while debugging.
- The consumer needs only `JSON.parse`; no decoding library or Schema Registry.
- The full event is kept, not flattened: `op` and `source.table` drive the counter, and `before`
  shows what an update or delete changed.
- The format on Kafka does not affect Grafana: the consumer writes its own log line and metric,
  and Grafana reads only those.

**Alternatives considered**:
- JSON with schemas on (Connect's default): every message repeats its full schema, about 5× the
  size, and the event sits under `.payload`.
- Avro with Schema Registry: smallest messages and enforced schema evolution, the usual choice at
  scale, but adds a service, a decoding library and unreadable messages, for no requirement here.

## D5. Node.js Kafka client

**Decision**: `@confluentinc/kafka-javascript` (1.11.0), using its kafkajs-compatible API.

**Rationale**:
- Actively maintained (last release October 2026), built on librdkafka, the C client most
  non-Java Kafka clients use.
- Its kafkajs-style API keeps the consumer code as simple as the most common tutorials.
- A maintained client over an abandoned one is a different trade-off from D1, where the
  vendor image added nothing over the official one.

**Alternatives considered**:
- `kafkajs` (2.2.4): pure JavaScript and the simplest, but no release since February 2023 and
  not tested against Kafka 4.x.
- `node-rdkafka`: also librdkafka, but an older callback-style API; the Confluent client is
  its successor.

## D6. Log collector

**Decision**: Fluent Bit.

**Rationale**:
- Lightweight (tens of MB of memory, starts in about a second), so it doesn't slow the stack.
- Vendor-neutral, a CNCF project, and the standard collector on Kubernetes: if this system moved
  to Kubernetes, the collector and its configuration would carry over.
- The consumer already writes JSON, so no heavy processing is needed in the collector.

**Alternatives considered**:
- Filebeat: built for Elasticsearch, but tied to Elastic's ecosystem and best kept at the same
  version as Elasticsearch.
- Logstash: powerful transformations, but about 1 GB of memory to forward JSON lines.

## D7. How Fluent Bit receives the consumer's logs

**Decision**: Docker's `fluentd` logging driver on the consumer service, sending to Fluent Bit's
`forward` input on port 24224, with `fluentd-async: "true"`.

**Rationale**:
- Only the consumer's logs are shipped; no filtering out other containers.
- No host log directories mounted and no root access to them: smaller exposure than tailing
  Docker's files.
- `fluentd-async` lets the consumer start even if Fluent Bit is not ready yet; without it, Docker
  refuses to start the container.
- `docker logs` keeps working, because Docker keeps a local copy alongside the driver.

**Alternatives considered**:
- Fluent Bit tailing `/var/lib/docker/containers`: no change to the consumer, but it collects
  every container's logs, depends on host paths, and needs root access to them.
- The consumer writing a log file to a shared volume: the assignment requires logging to the
  console, and two outputs would have to be kept in sync.

## D8. Elasticsearch version, and all pinned versions

**Decision**: Elasticsearch 8.19.26, the last patched 8.x release.

**Rationale**: The collector and Grafana integrations are most proven against 8.x; under a
deadline, predictability is worth more than the newest major version (9.5.7).

**Pinned versions** (Principle: no `latest`): MySQL 8.4.13 (the assignment requires MySQL 8; 8.4
is the long-term-support line), Kafka 4.3.2, Debezium Connect 3.7.1.Final, Fluent Bit 5.1.5,
Elasticsearch 8.19.26, Prometheus v3.15.1, Grafana 13.2.7, Node.js 22 LTS. Where two lines were
current, the patched release of the previous minor line was preferred over a fresh minor.
