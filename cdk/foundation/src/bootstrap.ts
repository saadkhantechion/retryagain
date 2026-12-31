import { readFileSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { Fn } from "aws-cdk-lib";

function install(source: string, target: string) {
  const payload = gzipSync(readFileSync("common/" + source)).toString("base64");
  return "echo " + payload + " | base64 -d | gzip -d > " + target;
}

export function bootstrap(values: Record<string, string | number>) {
  const settings = Object.entries(values)
    .map(([key, value]) => key + "=" + value)
    .join("\n");
  return Fn.base64(`#!/bin/bash
set -euo pipefail
umask 077
mkdir -p /usr/local/lib
cat >/etc/retryagain-broker <<'EOF'
${settings}
EOF
${install("broker.sh", "/usr/local/lib/retryagain.sh")}
${install("host.sh", "/usr/local/lib/retryagain-host.sh")}
${install("identity.sh", "/usr/local/lib/retryagain-identity.sh")}
cat >/etc/systemd/system/retryagain.service <<'EOF'
[Unit]
After=network-online.target docker.service
Wants=network-online.target
Requires=docker.service
StartLimitIntervalSec=0
[Service]
ExecStart=/bin/bash /usr/local/lib/retryagain-host.sh
ExecStop=-/usr/bin/docker stop -t 60 retryagain
Restart=always
RestartSec=15
TimeoutStopSec=90
[Install]
WantedBy=multi-user.target
EOF
cat >/etc/systemd/system/retryagain-health.service <<'EOF'
[Service]
Type=oneshot
ExecStart=/bin/bash /usr/local/lib/retryagain-host.sh monitor
TimeoutStartSec=55
EOF
cat >/etc/systemd/system/retryagain-health.timer <<'EOF'
[Timer]
OnBootSec=90
OnUnitActiveSec=60
AccuracySec=5
[Install]
WantedBy=timers.target
EOF
for i in {1..30}; do
  dnf install -y docker jq openssl xfsprogs diffutils && break
  sleep 15
done
systemctl daemon-reload
systemctl enable --now docker
systemctl enable --now retryagain.service retryagain-health.timer
source /etc/retryagain-broker
if [[ $NODE == 1 ]]; then
  for i in {1..80}; do
    if [[ -f /run/retryagain/setup-complete ]] &&
       docker exec retryagain bash /run/broker/broker.sh check &&
       aws secretsmanager describe-secret --region "$REGION" --secret-id "$PRODUCER_ARN" --output json | jq -e 'any(.VersionIdsToStages[][]; . == "AWSCURRENT")' &&
       aws secretsmanager describe-secret --region "$REGION" --secret-id "$CONSUMER_ARN" --output json | jq -e 'any(.VersionIdsToStages[][]; . == "AWSCURRENT")'; then
      aws cloudformation signal-resource --region "$REGION" --stack-name "$STACK_ID" --logical-resource-id "$READY_ID" --unique-id "$VOLUME" --status SUCCESS && break
    fi
    sleep 15
  done
fi
`);
}
