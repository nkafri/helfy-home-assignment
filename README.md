# Helfy CDC Ecosystem

Changes in a MySQL database are captured with Debezium, sent through Kafka to a Node.js consumer,
and shown in Grafana: the raw events from Elasticsearch, and counts per operation from Prometheus.

## Run

    docker-compose up

`docker compose up` works too. The first run downloads the images; after that the stack is up in
about a minute. A load generator starts making changes after 30 seconds, so the dashboards fill
on their own.

Needs Docker with Compose and about 6 GB of free memory. Host ports are set in `.env`; if one is
already taken on your machine, change it there. To start over from empty: `docker compose down -v`.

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

## Load test

To simulate a spike, run 20 load generators, then scale back to one:

    docker compose up -d --scale loadgen=20
    docker compose up -d --scale loadgen=1

Or insert 10,000 rows at once:

    docker compose exec mysql mysql -uapp -papp-local-only shop -e "
      SET SESSION cte_max_recursion_depth = 10000;
      INSERT INTO orders (customer_id, product_id, quantity)
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 10000)
      SELECT 1 + i % 3, 1 + i % 3, 1 FROM n;"

What I measured on a laptop: with 20 generators (about 4 changes per second), the time from a
MySQL commit to the consumer stayed around one second. The 10,000-row burst was fully counted and
indexed in Elasticsearch within 4 seconds, with exactly 10,000 in both, and the consumer lag
drained back to 0.

## Decisions

The reasoning and the alternatives I considered are in
[specs/001-cdc-pipeline/research.md](specs/001-cdc-pipeline/research.md). The main ones:

- Kafka 4.3 in KRaft mode, since ZooKeeper was removed in Kafka 4.0
- The connector is registered by a one-shot container with an idempotent `PUT`
- Plain JSON messages, no Schema Registry
- Fluent Bit as the log collector, fed by Docker's fluentd logging driver
- Snapshot reads are counted as `snapshot` and kept out of the pie, because reading existing
  rows at startup isn't a change

## Not production-ready

- Passwords sit in a committed `.env`, Elasticsearch has security off, and Grafana allows
  anonymous viewing.
- One Kafka broker and one Elasticsearch node, with no replication.
- Delivery is at-least-once: if the consumer crashes, a few events can be counted twice.
- The pie comes from Prometheus samples, so it's a close estimate; Elasticsearch has the exact list.
- Fluent Bit has no healthcheck, because its image has no shell to run one.

## If a check fails

Each FAIL line in `verify.sh` names the layer to look at:

| FAIL | Look at |
|---|---|
| services | `docker compose ps`, then `docker compose logs <service>` |
| connect | `curl localhost:8083/connectors/mysql-cdc/status` (the `trace` field holds the error), `docker compose logs connector-init` |
| kafka | `docker compose exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list` |
| consumer | `docker compose logs consumer`, and its lag: `docker compose exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --all-groups` |
| elasticsearch | `curl localhost:2020/api/v1/health` (Fluent Bit), `docker compose logs fluent-bit` |
| prometheus | http://localhost:9090/targets: the consumer target should be UP |
| grafana | on a stack less than a minute old, wait and run again: the pie needs two Prometheus scrapes |

To stop everything: `docker compose down`. To also delete the data: `docker compose down -v`.

## How this was built

Built with AI assistance (Claude Code with GitHub Spec Kit). The design decisions and their
reasoning are mine, recorded in `specs/001-cdc-pipeline/`.
