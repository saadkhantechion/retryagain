#!/bin/bash
set -euo pipefail
umask 077
cd /tmp
export PATH=/opt/kafka/bin:$PATH
source /run/broker/settings
data=/var/lib/kafka/data
topic=retryagain.execution.v1
login='org.apache.kafka.common.security.plain.PlainLoginModule required'
admin="$login username=\"broker\" password=\"$ADMIN\" user_broker=\"$ADMIN\""
if [[ -n ${INGRESS:-} ]]; then
  admin+=" user_ingress=\"$INGRESS\" user_bulk=\"$BULK\" user_publisher=\"$PUBLISHER\""
fi
if [[ ${1:-start} == start ]]; then
cat > server.properties <<EOF
process.roles=broker,controller
node.id=$NODE
controller.quorum.voters=$VOTERS
listeners=INTERNAL://:9094,CONTROLLER://:9095
advertised.listeners=INTERNAL://$HOST:9094,CONTROLLER://$HOST:9095
listener.security.protocol.map=INTERNAL:SASL_SSL,CONTROLLER:SASL_SSL
controller.listener.names=CONTROLLER
inter.broker.listener.name=INTERNAL
sasl.enabled.mechanisms=PLAIN
sasl.mechanism.inter.broker.protocol=PLAIN
sasl.mechanism.controller.protocol=PLAIN
listener.name.internal.plain.sasl.jaas.config=$admin user_scheduler="$PRODUCER" user_executor="$CONSUMER";
listener.name.controller.plain.sasl.jaas.config=$admin;
ssl.keystore.type=PEM
ssl.keystore.location=/run/broker/server.pem
ssl.truststore.type=PEM
ssl.truststore.location=/run/broker/ca.pem
ssl.endpoint.identification.algorithm=https
authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer
super.users=User:broker
allow.everyone.if.no.acl.found=false
auto.create.topics.enable=false
unclean.leader.election.enable=false
offsets.topic.replication.factor=$RF
offsets.topic.num.partitions=3
transaction.state.log.replication.factor=$RF
transaction.state.log.min.isr=$ISR
min.insync.replicas=$ISR
log.dirs=$data
EOF
fi
client() {
  cat > "$1.properties" <<EOF
security.protocol=SASL_SSL
sasl.mechanism=PLAIN
sasl.jaas.config=$login username="$1" password="$2";
ssl.truststore.type=PEM
ssl.truststore.location=/run/broker/ca.pem
ssl.endpoint.identification.algorithm=https
request.timeout.ms=10000
default.api.timeout.ms=20000
EOF
}
if [[ ${1:-start} == start ]]; then client broker "$ADMIN"; fi
args=(--bootstrap-server "$HOST:9094" --command-config broker.properties)
case ${1:-start} in
  start)
    if [[ -f $data/meta.properties ]]; then
      grep -Fxq "cluster.id=$CLUSTER" "$data/meta.properties"
      grep -Fxq "node.id=$NODE" "$data/meta.properties"
    else
      [[ -z $(ls -A "$data") ]] || exit 42
      kafka-storage.sh format --cluster-id="$CLUSTER" -c server.properties
    fi
    exec kafka-server-start.sh /tmp/server.properties ;;
  setup)
    kafka-topics.sh "${args[@]}" --create --if-not-exists --topic "$topic" \
      --replication-factor "$RF" --partitions "$PARTITIONS" \
      --config min.insync.replicas="$ISR" --config retention.ms="$RETENTION"
    acl() { kafka-acls.sh "${args[@]}" --add --allow-principal "User:$1" --operation "$2" "$3" "$4"; }
    acl scheduler Write --topic "$topic"
    acl executor Read --topic "$topic"
    acl executor Read --group retryagain-executor-v1
    if [[ -n ${INGRESS:-} ]]; then
      ingress=retryagain.transactions.ingress
      bulk=retryagain.bulk-retry
      for stream in "$ingress" "$ingress.dlq" "$bulk" "$bulk.dlq"; do
        kafka-topics.sh "${args[@]}" --create --if-not-exists --topic "$stream" \
          --replication-factor "$RF" --partitions "$PARTITIONS" --config min.insync.replicas="$ISR" --config retention.ms="$RETENTION"
      done
      acl publisher Write --topic "$ingress"
      acl ingress Read --topic "$ingress"
      acl ingress Write --topic "$ingress.dlq"
      acl ingress Read --group retryagain-ingress-v1
      acl bulk Read --group retryagain-bulk-v1
      acl bulk Read --topic "$ingress.dlq"
      acl bulk Write --topic "$ingress"
      for stream in "$bulk" "$bulk.dlq"; do
        acl bulk Read --topic "$stream"
        acl bulk Write --topic "$stream"
      done
    fi
    ;;
  check)
    description=$(kafka-topics.sh "${args[@]}" --describe --topic "$topic")
    echo "$description" | grep -F "PartitionCount: $PARTITIONS" | grep -F "ReplicationFactor: $RF" | grep -F "min.insync.replicas=$ISR" | grep -F "retention.ms=$RETENTION"
    echo "$description" | awk -v rf="$RF" '/Partition: / {for(i=1;i<=NF;i++) if($i=="Isr:" && split($(i+1),ids,",")==rf) ok++} END{exit ok!='"$PARTITIONS"'}'
    ;;
  test-clients)
    client scheduler "$PRODUCER"
    client executor "$CONSUMER"
    client invalid wrong ;;
  *) exit 2 ;;
esac
