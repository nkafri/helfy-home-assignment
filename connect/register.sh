#!/bin/sh
# Registers (or updates) the Debezium connector. Runs once in the connector-init container,
# after Connect's healthcheck passes. PUT is idempotent: safe to run on every start.
set -eu

echo "Registering connector mysql-cdc"
curl -fsS --retry 5 --retry-connrefused --retry-delay 3 \
  -X PUT -H "Content-Type: application/json" \
  --data @/connect/mysql-cdc.json \
  http://connect:8083/connectors/mysql-cdc/config
echo
echo "Connector registered"
