# Feature Specification: CDC Pipeline with Monitoring and Logging

**Feature Branch**: `001-cdc-pipeline`

**Created**: 2026-12-01

**Status**: Draft

**Input**: User description: "Build a complete ecosystem: a database whose every insert, update
and delete is captured as a change event and published to a message stream; a consumer that
processes each event, writes it as a structured log line and counts it by table and operation;
logs collected into a searchable store; metrics scraped; and dashboards provisioned
automatically. The whole system starts with one command. Schema is a small shop: customers, products, orders."

## Clarifications

### Session 2026-12-01

- Q: How are rows that existed before capture started treated? → A: Counted under their own
  label, `snapshot`, and excluded from the pie chart; a snapshot read is startup, not a change.
- Q: How do the dashboards get data on first open? → A: An automatic sample-traffic generator,
  stoppable with one command.
- Q: Which tables? → A: A small shop: `customers`, `products`, `orders`. Realistic updates
  (order status, stock), foreign keys, and three values for the per-table counter.
- Q: Is the pipeline tied to specific tables? → A: No. Capture, consumer and dashboards work
  for any table in the database; adding a table needs only SQL changes.

## User Scenarios & Testing *(mandatory)*

The actor in every story is the **reviewer**: the person who clones the repository, starts it and
checks that it works.

### User Story 1 - Start everything with one command (Priority: P1)

The reviewer clones the repository and runs one command. Without any further action, the
database exists with its tables and seed data, a default application user can log in, change
capture is running, and the dashboards are available.

**Why this priority**: every other story depends on it, and the assignment rejects any manual step.

**Independent Test**: from a clean clone with no leftover data, run the start command, wait for
every service to report healthy, then log in to the database with the default user and list the
tables.

**Acceptance Scenarios**:

1. **Given** a clean clone and no existing data, **When** the reviewer runs the start command,
   **Then** every service reaches a healthy state with no further action.
2. **Given** the system has started, **When** the reviewer logs in with the default user's
   credentials, **Then** all three tables exist and contain the seed rows.
3. **Given** the system was started before, **When** the reviewer stops it and starts it again,
   **Then** it comes back healthy without duplicate setup errors.

---

### User Story 2 - Every data change is captured (Priority: P1)

The reviewer inserts, updates and deletes rows in any table. Each change is published to the
message stream as an event that names the table, the operation, and the row before and after.

**Why this priority**: change capture is the core of the assignment; stories 3 and 4 only observe it.

**Independent Test**: perform one insert, one update and one delete, then read the stream
directly and see three events with the matching operations.

**Acceptance Scenarios**:

1. **Given** the system is running, **When** a row is inserted, **Then** an event with operation
   `insert` and the new row's values appears on the stream.
2. **Given** a row exists, **When** it is updated, **Then** an event with operation `update`
   carrying both the old and the new values appears.
3. **Given** a row exists, **When** it is deleted, **Then** an event with operation `delete`
   carrying the removed row's values appears.

---

### User Story 3 - Each event is logged and counted (Priority: P2)

A consumer reads every event from the stream, writes one structured log line per event, and
increments a counter labelled with the table name and the operation. The counter is readable at
a metrics endpoint on port 65530.

**Why this priority**: it turns raw events into the logs and metrics the dashboards need.

**Independent Test**: perform one change, then see one matching structured log line in the
consumer's output, and see the counter for that table and operation go up by one.

**Acceptance Scenarios**:

1. **Given** the consumer is running, **When** an event arrives, **Then** it writes exactly one
   single-line structured log entry containing at least the table, the operation and the time of
   the change.
2. **Given** the consumer is running, **When** an event arrives, **Then** the counter for that
   table and operation increases by exactly one.
3. **Given** a delete event, **When** the stream also emits an empty follow-up marker for that
   delete, **Then** the consumer neither crashes nor counts the marker as a second change.

---

### User Story 4 - The reviewer sees the events on dashboards (Priority: P3)

Without any manual setup, the dashboard tool shows a raw list of change events from the log
store, and a pie chart of changes in the last hour split by operation, from the metrics store.

**Why this priority**: it is the visible proof that stories 2 and 3 work end to end.

**Independent Test**: perform a mix of changes, open the dashboard, and see each change in the
list and the pie chart's slices match the counts performed.

**Acceptance Scenarios**:

1. **Given** changes have happened, **When** the reviewer opens the dashboard, **Then** the event
   list shows each change with its table, operation and time.
2. **Given** a known mix of inserts, updates and deletes within the last hour, **When** the
   reviewer opens the pie chart, **Then** its slices match that mix.

---

### Edge Cases

- **Rows that existed before capture started**: the seed rows are read once when capture first
  starts. These initial-read events are logged and counted under their own operation label,
  `snapshot`, and are left out of the pie chart, which shows only insert, update and delete.
- **Delete markers**: the stream may follow each delete with an empty marker message; it must
  be skipped, not counted, and must not crash the consumer.
- **Consumer restart**: after a restart the consumer resumes from where it left off, with no
  events skipped. The counter resets to zero, which the metrics store handles as a restart.
- **Slow startup**: a dependent service started before its dependency is ready waits instead of
  failing.
- **Empty dashboards**: a small sample-traffic generator makes a random insert, update or delete
  every few seconds, so the dashboards show data on first open. The reviewer can stop it with one
  command to test with their own changes only.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The system MUST start completely with one command and no manual steps.
- **FR-002**: On first start, the database MUST create its three tables, load seed rows, and create
  a default application user with a password.
- **FR-003**: Every insert, update and delete on any table in the application database MUST produce
  exactly one change event on the message stream.
- **FR-004**: Each change event MUST identify the table, the operation, and the row values before
  and/or after the change.
- **FR-005**: Change capture MUST be registered and started automatically during startup.
- **FR-006**: The consumer MUST write one single-line structured (JSON) log entry per change event
  to its standard output.
- **FR-007**: The consumer MUST keep a counter of change events labelled by table and operation,
  exposed on a metrics endpoint at port 65530.
- **FR-008**: The consumer MUST skip empty delete-marker messages without failing.
- **FR-009**: Consumer log entries MUST be collected into a searchable log store automatically.
- **FR-010**: The metrics store MUST collect the consumer's counter automatically.
- **FR-011**: A dashboard MUST be provisioned automatically showing the raw list of change events
  from the log store.
- **FR-012**: A pie chart MUST be provisioned automatically showing changes in the last hour split
  by operation (insert, update, delete), from the metrics store.
- **FR-013**: Every service MUST report readiness, and services MUST start only after the
  services they depend on are ready.
- **FR-015**: Initial-read (snapshot) events MUST be logged and counted under the operation label
  `snapshot`, and MUST NOT appear in the pie chart.
- **FR-016**: The system MUST include a sample-traffic generator that starts automatically and can
  be stopped independently of every other service.
- **FR-014**: The repository MUST include a README with setup and run instructions, a decision log,
  and the list of local-only security shortcuts.

### Key Entities

- **Customer**: a person who buys. Attributes: identifier, name, email, created time.
- **Product**: an item for sale. Attributes: identifier, name, price, stock quantity.
- **Order**: one customer buying one product. Attributes: identifier, customer, product,
  quantity, status (pending, paid, shipped, cancelled), created time. Each order references
  exactly one customer and one product.
- **Change event**: a record of one insert, update or delete. Attributes: source table,
  operation, row values before, row values after, time of the change.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: From a clean clone, the system reaches a fully healthy state with one command and
  zero further actions in under 5 minutes on a typical laptop (first run, including image downloads
  excluded).
- **SC-002**: 100% of inserts, updates and deletes made during a test session appear as change
  events, with no duplicates and no losses.
- **SC-003**: A change appears in the consumer's log output within 5 seconds of being made.
- **SC-004**: A change appears on the dashboards within 1 minute of being made.
- **SC-005**: With the traffic generator stopped, after a mix of N inserts, M updates and K deletes,
  the pie chart's last-hour slices grow by exactly N, M and K.
- **SC-006**: Stopping the whole system, deleting all its data and starting it again reproduces
  the same working state with no manual fixes.

## Assumptions

- The tables are `customers`, `products` and `orders`: a small shop chosen for realistic updates
  and foreign keys. They are test data for the pipeline, not a data model under evaluation.
- The pipeline is table-agnostic: adding a table requires only schema changes.
- The system runs on one machine with Docker available and at least 8 GB of memory free for
  containers.
- The system is a local demonstration. Credentials are kept in a local configuration file and
  transport security is off, as recorded in the constitution (Principle VII).
- Changes are made by the reviewer through a database client; no application front end is built.
- The counter is in-memory and resets when the consumer restarts; the metrics store's
  rate-of-change functions account for such resets.
