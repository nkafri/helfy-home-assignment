#!/bin/bash
# Makes a random change every few seconds so the dashboards show live data.
# Stop it with: docker compose stop loadgen
set -euo pipefail

export MYSQL_PWD="$MYSQL_PASSWORD"   # read by the mysql client; keeps the password off the command line
INTERVAL="${LOADGEN_INTERVAL:-5}"

# Give Prometheus two scrapes to see every counter at 0 first; increase() cannot count
# changes that happen before a series' first scrape.
sleep "${LOADGEN_STARTUP_DELAY:-30}"

sql() { mysql -h mysql -u "$MYSQL_USER" "$MYSQL_DATABASE" -e "$1"; }

while true; do
  case $((RANDOM % 5)) in
    0|1) action=insert
         sql "INSERT INTO orders (customer_id, product_id, quantity)
              SELECT c.id, p.id, 1 + FLOOR(RAND() * 3)
              FROM customers c CROSS JOIN products p ORDER BY RAND() LIMIT 1" ;;
    2|3) action=update
         sql "UPDATE orders
              SET status = CASE status WHEN 'pending' THEN 'paid'
                                       WHEN 'paid'    THEN 'shipped'
                                       ELSE 'pending' END
              ORDER BY RAND() LIMIT 1" ;;
    4)   action=delete
         sql "DELETE FROM orders ORDER BY RAND() LIMIT 1" ;;
  esac
  echo "{\"time\":\"$(date -u +%FT%TZ)\",\"msg\":\"loadgen\",\"action\":\"$action\"}"
  sleep "$INTERVAL"
done
