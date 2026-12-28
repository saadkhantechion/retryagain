#!/bin/bash
set -euo pipefail
umask 077
source /etc/retryagain-broker
export AWS_DEFAULT_REGION="$REGION"
export AWS_PAGER=""
image=apache/kafka:4.2.0
work=/run/retryagain
mkdir -p "$work" /mnt/kafka
cd "$work"
if [[ ${1:-} == monitor ]]; then
  ready=0
  if docker exec retryagain bash /run/broker/broker.sh check &&
     openssl x509 -in ca.pem -checkend 2592000 -noout &&
     [[ $(df --output=pcent /mnt/kafka | tail -1 | tr -dc '0-9') -lt 85 ]]; then
    ready=1
  fi
  aws cloudwatch put-metric-data --namespace RetryAgain/Kafka --metric-name Ready \
    --dimensions "Broker=$LABEL" --value "$ready"
  exit
fi

# NVMe device numbers change on replacement. Only use the exact attached EBS serial.
disk=/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_${VOLUME/-/}
[[ -b $disk && $(lsblk -dn -o SERIAL "$disk") == "${VOLUME/-/}" ]]
if ! mountpoint -q /mnt/kafka; then
  if [[ -z $(lsblk -dn -o FSTYPE "$disk") ]]; then
    signatures=$(wipefs --noheadings --output TYPE "$disk")
    [[ -z $signatures && $(lsblk -nr "$disk" | wc -l) == 1 ]]
    # Some new encrypted EBS devices return nonzero bytes. Require explicit
    # one-use authorization for that exact volume after independent verification.
    permit=/run/retryagain-initialize-volume
    if cmp -s -n 1048576 "$disk" /dev/zero; then
      :
    else
      [[ $? == 1 ]] # Never authorize an I/O error.
      [[ -f $permit && ! -L $permit && $(stat -c %u:%a "$permit") == 0:600 ]]
      [[ $(cat "$permit") == "$VOLUME" ]]
      rm -- "$permit"
    fi
    mkfs.xfs "$disk"
  fi
  [[ $(blkid -s TYPE -o value "$disk") == xfs ]]
  mount -o nodev,nosuid,noexec "$disk" /mnt/kafka
fi
[[ $(readlink -f "$(findmnt -n -o SOURCE /mnt/kafka)") == "$(readlink -f "$disk")" ]]
[[ ! -L /mnt/kafka/data ]]
install -d -o 1000 -g 1000 -m 700 /mnt/kafka/data
docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"

get() { aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text; }
# A stable idempotency token prevents overwriting a previous bootstrap on retry.
put() {
  aws secretsmanager put-secret-value --secret-id "$1" --secret-string "file://$2" \
    --client-request-token "$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)" >/dev/null
}
describe() { aws secretsmanager describe-secret --secret-id "$IDENTITY" --output json; }
PROFILE=/etc/retryagain-broker
source /usr/local/lib/retryagain-identity.sh
cp /usr/local/lib/retryagain.sh broker.sh
chgrp 1000 . server.pem ca.pem settings broker.sh
chmod 750 .
chmod 640 server.pem ca.pem settings broker.sh
docker rm -f retryagain >/dev/null 2>&1 || true
docker run --rm --name retryagain --network host --cap-drop ALL --security-opt no-new-privileges \
  -v "$work:/run/broker:ro,Z" -v /mnt/kafka/data:/var/lib/kafka/data:Z \
  -e KAFKA_HEAP_OPTS="-Xms384m -Xmx640m" --entrypoint bash "$image" /run/broker/broker.sh &
pid=$!
if [[ $NODE == 1 ]]; then
  until docker exec retryagain bash /run/broker/broker.sh setup; do
    kill -0 "$pid"
    sleep 15
  done
fi
wait "$pid"
