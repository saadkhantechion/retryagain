if ! get "$IDENTITY" > identity.json; then
  [[ $NODE == 1 && ! -f /mnt/kafka/data/meta.properties ]]
  versions=$(describe)
  [[ $(jq '.VersionIdsToStages // {} | length' <<< "$versions") == 0 ]]
  openssl req -newkey rsa:3072 -nodes -x509 -days 365 -subj "/CN=$HOST" \
    -addext "subjectAltName=$SAN" -keyout key -out ca.pem
  openssl pkcs8 -topk8 -nocrypt -in key -out server.pem
  cat ca.pem >>server.pem
  openssl rand -hex 24 >admin
  openssl rand -hex 24 >producer
  openssl rand -hex 24 >consumer
  openssl rand -base64 16 | tr '+/' '-_' | tr -d '=\n' >cluster
  jq -n --rawfile pem server.pem --rawfile ca ca.pem --rawfile admin admin \
    --rawfile producer producer --rawfile consumer consumer --rawfile cluster cluster \
    '{pem:$pem,ca:$ca,admin:$admin,producer:$producer,consumer:$consumer,cluster:$cluster}' > identity.json
  put "$IDENTITY" identity.json
  rm -f key admin producer consumer cluster
fi
jq -er '.pem' identity.json >server.pem
jq -er '.ca' identity.json >ca.pem
if [[ $NODE == 1 ]]; then
  login() {
    jq --arg name "$1" --arg field "$2" \
      '{username:$name,password:(.[$field]|rtrimstr("\n")),ca:(.ca|@base64)}' identity.json > login.json
    if get "$3" > current.json; then
      jq -e --slurp '.[0]==.[1]' current.json login.json >/dev/null
    else
      put "$3" login.json
    fi
  }
  login scheduler producer "$PRODUCER_ARN"
  login executor consumer "$CONSUMER_ARN"
  rm -f login.json current.json
fi
grep -E '^(NODE|HOST|VOTERS|RF|ISR|PARTITIONS|RETENTION)=' "$PROFILE" >settings
jq -er '["cluster","admin","producer","consumer"][] as $k | ($k|ascii_upcase)+"="+(.[$k]|rtrimstr("\n")|@sh)' identity.json >> settings
rm -f identity.json
