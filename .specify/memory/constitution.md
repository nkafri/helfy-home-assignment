# Helfy CDC Ecosystem Constitution

## Core Principles

### I. One Command, Zero Manual Steps

From a clean clone, `docker-compose up` MUST bring up the whole system in a working state:
tables created, default user created, Debezium connector registered, Grafana datasources and
dashboards loaded. No step may require a person to run a command, call an API or click in a UI.

Rationale: the assignment requires it, and a reviewer judges the system by what happens after
that single command.

### II. Everything as Code

All configuration MUST live in the repository and be applied automatically: database schema and
seed data, the connector configuration, collector configuration, Prometheus scrape config,
Grafana datasources and dashboards. Nothing is configured by hand in a UI.

Rationale: one source of truth for the whole stack, as with Terraform. Deleting everything and
running the command again MUST reproduce the same system.

### III. Explicit Startup Order

Every service MUST define a healthcheck that reflects real readiness, not just a running process.
A service that depends on another MUST wait for that dependency's healthcheck
(`depends_on: condition: service_healthy`, or `service_completed_successfully` for one-shot jobs).

Rationale: without it, Principle I fails. A one-shot job such as connector registration would
run before its target is ready and fail.

### IV. Simple Over Clever

Every component MUST be explainable in one sentence and MUST trace back to a requirement in the
assignment. No tool, layer or abstraction is added unless a requirement needs it.

Rationale: it fits a 24-hour limit, and every added component is one more thing to defend in the
follow-up interview.

### V. Structured and Observable

Application logs MUST be single-line JSON on stdout. Every service we write MUST expose a health
signal, and the consumer MUST expose Prometheus metrics.

Rationale: logs are a contract with the log collector. With JSON, Elasticsearch gets separate
fields (table, operation, timestamp) and needs no parsing rules.

### VI. Verify Each Layer Before the Next

The system is built layer by layer: database → Kafka → Kafka Connect + Debezium → consumer →
Prometheus → Elasticsearch + collector → Grafana. Each layer MUST have a written check command
with an expected result, and the check MUST pass before the next layer starts.

Rationale: with about nine containers, testing only at the end hides which link broke.

### VII. Local-Only Security, Stated Openly

Credentials live in a `.env` file. Elasticsearch security and TLS are off. These are deliberate
choices for a local assignment, and the README MUST list them along with what a production setup
would change.

Rationale: proper security (TLS, secret stores, authenticated Elasticsearch) costs hours and
complicates every connection. Deferring it is acceptable only when it is written down.

## Technology Constraints

The stack is fixed by the assignment: MySQL 8, Debezium on Kafka Connect, Apache Kafka, a Node.js
consumer, Elasticsearch with one log collector, Prometheus and Grafana, all run with Docker and
Docker Compose. The consumer's metrics endpoint MUST listen on port 65530. Image versions MUST be
pinned; `latest` tags are not allowed.

## Development Workflow

- Each technical choice is recorded in the feature's `research.md` as Decision / Rationale /
  Alternatives considered, in words the author can defend in an interview.
- Implementation proceeds one layer at a time, following Principle VI, rather than in a single
  pass.
- The final check is `docker-compose down -v && docker-compose up` from a clean clone, followed
  by an insert, an update and a delete that appear in both Grafana panels.

## Governance

This constitution takes precedence over other project practices. The plan and tasks MUST be
checked against it, and any exception MUST be justified in writing in the plan. Amendments update
this file and bump its version: MAJOR for removing or redefining a principle, MINOR for adding
one, PATCH for wording.

**Version**: 1.0.0 | **Ratified**: 2026-12-01 | **Last Amended**: 2026-12-01
