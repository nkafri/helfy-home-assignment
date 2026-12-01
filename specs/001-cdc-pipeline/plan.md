# Implementation Plan: CDC Pipeline with Monitoring and Logging

**Branch**: `001-cdc-pipeline` | **Date**: 2026-12-01 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/001-cdc-pipeline/spec.md`

## Summary

MySQL 8 records every change in its binlog. Debezium, running inside Kafka Connect, reads the
binlog and publishes one JSON event per change to a Kafka topic per table. A Node.js consumer
reads those topics, writes one JSON log line per event to stdout and increments a Prometheus
counter labelled by table and operation. Docker ships the consumer's stdout to Fluent Bit, which
indexes it in Elasticsearch. Prometheus scrapes the counter. Grafana is provisioned with both
datasources and one dashboard. Every technical choice is recorded in [research.md](research.md).

## Technical Context

**Language/Version**: Node.js 24 LTS (consumer); SQL (MySQL 8.4); shell (registration, load generator)

**Primary Dependencies**: `@confluentinc/kafka-javascript`, `prom-client`

**Storage**: MySQL 8.4.13 (source data), Kafka 4.3.2 (change events), Elasticsearch 8.19.26 (logs),
Prometheus v3.15.1 (metrics)

**Testing**: one check per layer, run by hand with an expected result (Principle VI); final
clean-run check from an empty state

**Target Platform**: one Linux/macOS machine with Docker and Docker Compose

**Project Type**: containerised data pipeline

**Performance Goals**: change visible in consumer logs within 5 s, on dashboards within 1 min

**Constraints**: one `docker-compose up`, no manual steps; about 8 GB of memory available

**Scale/Scope**: demonstration volume (a change every few seconds), one Kafka broker

## Constitution Check

| Principle | How the plan meets it |
|---|---|
| I. One command | Connector registered by `connector-init`; Grafana provisioned from files; schema and users from MySQL init scripts and env vars |
| II. Everything as code | Every config file listed in the layout below lives in the repo |
| III. Startup order | Healthcheck on every long-running service except Fluent Bit, whose distroless image has no shell to run one (its health endpoint is on :2020); nothing depends on it, because the consumer's logging driver is async; `depends_on` with `service_healthy`, `service_completed_successfully` for `connector-init` |
| IV. Simple over clever | 10 services, each tied to a requirement; Kafka has no host port; load generator is a shell loop |
| V. Structured and observable | Consumer logs single-line JSON and exposes `/metrics` on 65530 |
| VI. Verify each layer | Build order and checks below |
| VII. Local-only security | `.env` for credentials; Elasticsearch security off; README lists both |

One exception, under Principle III: Fluent Bit has no healthcheck (see above).

## Services

| Service | Image | Port on host | Depends on (healthy) |
|---|---|---|---|
| mysql | `mysql:8.4.13` | 3306 | – |
| kafka | `apache/kafka:4.3.2` | none (internal only) | – |
| connect | `quay.io/debezium/connect:3.7.1.Final` | 8083 | kafka, mysql |
| connector-init | `curlimages/curl` | – | connect |
| consumer | built from `consumer/` | 65530 | kafka, connector-init (completed) |
| loadgen | `mysql:8.4.13` running `loadgen.sh` | – | connector-init (completed) |
| elasticsearch | `elasticsearch:8.19.26` | 9200 | – |
| fluent-bit | `fluent/fluent-bit:5.1.5` | 24224, 2020 | elasticsearch |
| prometheus | `prom/prometheus:v3.15.1` | 9090 | – (monitoring must not depend on what it monitors) |
| grafana | `grafana/grafana:13.2.7` | 3000 | – (stays up to show broken datasources) |

Kafka has no host port: everything that talks to it runs inside the compose network, so one
internal listener is enough and `advertised.listeners` has a single value.

## Key design points

- **Default user**: created by the MySQL image from `MYSQL_USER` / `MYSQL_PASSWORD`; only the
  Debezium user and its grants are written in SQL.
- **Binlog**: set on the MySQL command line: `--server-id=1 --binlog-format=ROW
  --binlog-row-image=FULL`.
- **Connector**: captures the whole `shop` database (`database.include.list`), topic prefix
  `cdc`, so topics are `cdc.shop.<table>` and new tables need no config change. JSON converter
  with schemas off (D4).
- **Consumer**: subscribes by pattern `^cdc\.shop\..*`; maps `op` c/u/d/r to
  insert/update/delete/snapshot; skips null-value tombstones; pre-initialises the counter at 0
  for every known table × operation; counter `cdc_events_total{table, operation}`.
- **Pie chart query**: `sum by (operation) (increase(cdc_events_total{operation!="snapshot"}[1h]))`.
- **Logs**: consumer uses Docker's `fluentd` driver with `fluentd-async: "true"`, sending to `localhost:24224` because the driver runs in the Docker daemon on the host, outside the compose network; Fluent Bit
  writes to index `cdc-events` with `Suppress_Type_Name On`.

## Project Structure

### Documentation (this feature)

```text
specs/001-cdc-pipeline/
├── spec.md       # what and why
├── plan.md       # this file
├── research.md   # decisions D1–D8
└── tasks.md      # task list (next step)
```

### Source Code (repository root)

```text
docker-compose.yml          all services, healthchecks, startup order
.env                        usernames and passwords (local only, Principle VII)
mysql/init/01-schema.sql    customers, products, orders
mysql/init/02-seed.sql      sample rows
mysql/init/03-debezium.sql  Debezium user and replication grants
connect/mysql-cdc.json      connector config, sent with PUT
connect/register.sh         waits for Connect, sends the PUT
consumer/                   Dockerfile, package.json, src/index.js
loadgen/loadgen.sh          random insert/update/delete every few seconds
fluent-bit/fluent-bit.yaml  forward input → Elasticsearch output
prometheus/prometheus.yml   scrape consumer:65530
grafana/provisioning/       datasources (Elasticsearch, Prometheus) and dashboard loader
grafana/dashboards/cdc.json event table + pie chart
README.md                   run instructions, decision summary, security notes, debugging
```

**Structure Decision**: one directory per service holding only that service's configuration,
so each directory maps to one box in the architecture diagram.

## Build Order and Checks (Principle VI)

| Layer | Check | Expected |
|---|---|---|
| 1. MySQL | `SHOW TABLES` and `SELECT COUNT(*)` as the default user | 3 tables with seed rows |
| 2. Kafka | `kafka-topics.sh --list` | responds without error |
| 3. Connect + connector-init | `GET :8083/connectors/mysql-cdc/status` | connector and task `RUNNING` |
| | read `cdc.shop.orders` after an `UPDATE` | an event with `op: "u"` |
| 4. Consumer | `docker compose logs consumer` | one JSON line per change |
| | `curl :65530/metrics` | `cdc_events_total{table=...,operation=...}` |
| 5. Prometheus | `:9090/targets` | consumer target `UP` |
| 6. Elasticsearch + Fluent Bit | `curl :9200/cdc-events/_count` | count grows with changes |
| 7. Grafana | open `:3000` | event table and pie chart show data |
| 8. Load generator + clean run | `down -v && up`, then one insert, update and delete by hand | all panels update; works with both `docker compose` and `docker-compose` |

## Complexity Tracking

No constitution violations to justify.
