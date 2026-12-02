#!/usr/bin/env bash
# End-to-end check. Makes one insert, update and delete on a new customer, then confirms every
# layer saw them. Run after `docker-compose up`:  ./scripts/verify.sh
# Exit code 0 means every layer passed.
set -uo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a

failures=0
pass() { printf '  PASS  %-15s %s\n' "$1" "$2"; }
fail() { printf '  FAIL  %-15s %s\n' "$1" "$2"; failures=$((failures + 1)); }

# Re-run a check every 2 s until it succeeds or $1 seconds pass.
retry() { local deadline=$((SECONDS + $1)); shift; until "$@"; do ((SECONDS >= deadline)) && return 1; sleep 2; done; }

# Prints -1 when the consumer cannot be reached, so the comparisons fail cleanly.
counter() {
  local v
  v=$(curl -s localhost:${CONSUMER_METRICS_PORT:-65530}/metrics | grep "^cdc_events_total{table=\"customers\",operation=\"$1\"}" | awk '{print $2}')
  echo "${v:--1}"
}
prom_counter() {
  curl -s localhost:${PROMETHEUS_PORT:-9090}/api/v1/query --data-urlencode \
    "query=cdc_events_total{table=\"customers\",operation=\"$1\"}" | sed -n 's/.*,"\([0-9.]*\)"\].*/\1/p'
}

echo "Verifying the CDC pipeline"

# 0. Every service with a healthcheck reports healthy.
for s in mysql kafka connect consumer elasticsearch prometheus grafana; do
  docker compose ps "$s" --format '{{.Status}}' | grep -q '(healthy)' || fail "services" "$s is not healthy"
done
((failures == 0)) && pass "services" "all healthchecks green"

# 1. MySQL: one insert, update and delete as the default user. On a fresh stack, first wait
# until the consumer has seen the customers table, so the baseline is a real number.
seen_customers() { (($(counter snapshot) >= 0)); }
retry 60 seen_customers || fail "consumer" "never saw the customers table"
base_i=$(counter insert); base_u=$(counter update); base_d=$(counter delete)
id=$(docker compose exec -T -e MYSQL_PWD="$MYSQL_PASSWORD" mysql mysql -N -u "$MYSQL_USER" "$MYSQL_DATABASE" -e "
  INSERT INTO customers (name, email) VALUES ('Verify', CONCAT('verify-', UUID(), '@example.com'));
  SET @id = LAST_INSERT_ID();
  UPDATE customers SET name = 'Verify (updated)' WHERE id = @id;
  DELETE FROM customers WHERE id = @id;
  SELECT @id;")
if [[ "$id" =~ ^[0-9]+$ ]]; then pass "mysql" "inserted, updated, deleted customer $id"; else fail "mysql" "change failed: $id"; exit 1; fi

# 2. Connect: the connector and its task are running.
running=$(curl -s localhost:${CONNECT_PORT:-8083}/connectors/mysql-cdc/status | grep -o '"state":"RUNNING"' | wc -l)
if ((running == 2)); then pass "connect" "connector and task RUNNING"; else fail "connect" "connector or task not RUNNING"; fi

# 3. Kafka: 3 change events plus the delete's tombstone, all keyed by the row id.
kafka_ok() {
  local n
  n=$(docker compose exec -T kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
      --topic cdc.shop.customers --from-beginning --timeout-ms 5000 --formatter-property print.key=true 2>/dev/null \
      | grep -c "^{\"id\":$id}")
  ((n == 4))
}
if retry 30 kafka_ok; then pass "kafka" "4 messages for id $id (insert, update, delete, tombstone)"; else fail "kafka" "expected 4 messages for id $id"; fi

# 4. Consumer: each counter went up by exactly one.
consumer_ok() { (($(counter insert) == base_i + 1 && $(counter update) == base_u + 1 && $(counter delete) == base_d + 1)); }
if retry 30 consumer_ok; then pass "consumer" "insert, update, delete counters +1 each"; else fail "consumer" "counters did not move by exactly 1"; fi

# 5. Elasticsearch: the three log lines were indexed.
es_ok() { curl -s "localhost:${ELASTICSEARCH_PORT:-9200}/cdc-events/_count?q=table:customers%20AND%20key.id:$id" | grep -q '"count":3,'; }
if retry 60 es_ok; then pass "elasticsearch" "3 log documents for id $id"; else fail "elasticsearch" "expected 3 documents for id $id"; fi

# 6. Prometheus: a scrape picked up the new counter value.
prom_ok() { [[ "$(prom_counter delete)" == "$((base_d + 1))" ]]; }
if retry 45 prom_ok; then pass "prometheus" "scraped the new delete count"; else fail "prometheus" "scrape did not reach the new value"; fi

# 7. Grafana: the dashboard is provisioned and its pie query answers, as an anonymous viewer.
# increase() needs two scrapes of a series, so on a fresh stack the pie can take ~30 s to answer.
pie_ok() {
  curl -s -H 'Content-Type: application/json' localhost:${GRAFANA_PORT:-3000}/api/ds/query -d \
    '{"queries":[{"refId":"A","datasource":{"uid":"prometheus"},"expr":"sum by (operation) (increase(cdc_events_total{operation!=\"snapshot\"}[1h]))","instant":true}],"from":"now-1h","to":"now"}' | grep -q '"operation":"delete"'
}
code=$(curl -s -o /dev/null -w '%{http_code}' localhost:${GRAFANA_PORT:-3000}/api/dashboards/uid/cdc-pipeline)
if [[ "$code" == 200 ]] && retry 60 pie_ok; then
  pass "grafana" "dashboard provisioned, pie query answers"
else
  fail "grafana" "dashboard HTTP $code, or the pie query stayed empty"
fi

echo
if ((failures == 0)); then echo "All layers passed."; else echo "$failures check(s) failed."; exit 1; fi
