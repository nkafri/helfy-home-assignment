# Helfy CDC Ecosystem

MySQL → Debezium → Kafka → Node.js consumer, with Elasticsearch, Prometheus and Grafana.
Setup and run instructions are added as each layer is built.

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
