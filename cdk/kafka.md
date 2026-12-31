# MS13.3 Kafka on EC2

The foundation stack provisions EC2 Kafka when kafka.mode is create.

## Local acceptance

Run `make cdk-test` and `make kafka-test` from the repository root. The Kafka test needs Bash, Docker, jq and OpenSSL with subjectAltName support. Run `sbt --server common/test schedulerService/compile executorService/compile` from scala-services.

The Kafka test runs two disposable Docker networks sequentially with no host port bindings. It runs the EC2 identity and broker scripts with a file-backed substitute for Secrets Manager and Docker volumes for persistent disks. It uses the Kafka CLI with a single partition to make order assertions deterministic. The CDK tests verify profile-specific partition counts. The test rejects invalid credentials and executor writes, then verifies two acknowledged messages across a restart or outage. It checks that each broker refuses disks with another cluster ID or node ID.

## Deployment and startup

1. Review the [deployment settings](README.md). Use separate account and region checks for each deployment. Choose a stable Amazon Linux 2023 x86_64 AMI via BrokerAmi before production changes. The default public parameter tracks updates. Review the CloudFormation change set for unintended simultaneous replacements. Confirm outbound HTTPS to Amazon Linux packages, Docker Hub, Secrets Manager, CloudWatch and Systems Manager. Use a verified image digest or an approved mirror before production rollout.
2. Deploy the appropriate foundation. Allow private DNS resolution. Worker connections use TCP 9094. The broker security group alone can reach controller port 9095. No public listener or SSH ingress is required.
3. Cloud-init installs Docker and systemd units. The host service waits by retrying until the [NVMe serial matches the expected EBS volume](https://docs.aws.amazon.com/ebs/latest/userguide/identify-nvme-ebs-device.html). It checks the disk for signatures and partitions before creating XFS. Kafka formats only an empty data directory. Preserve the volume, node number, hostname and cluster identity together.
4. Broker 1 initializes a random cluster ID, broker password, separate worker passwords and a shared self-signed TLS identity covering all broker DNS names. The private material belongs to the broker secret. Only the initial broker role can publish secrets. Both worker secrets carry username, password and the public certificate in base64 under ca. No private key is injected into ECS. Treat every broker as trusted with the entire cluster identity.
5. Kafka 4.2.0 runs combined broker/controller nodes with a static KRaft quorum and [SASL/PLAIN over TLS](https://kafka.apache.org/42/security/authentication-using-sasl/). Hostname verification remains enabled. Broker 1 creates retryagain.execution.v1 and grants [topic and group ACLs](https://kafka.apache.org/42/security/authorization-and-acls/). Scheduler can write. Executor can read and use group retryagain-executor-v1. Auto creation and unclean leader election are disabled. A single-broker setup has one replica and requires one acknowledgement from the in-sync set. A replicated three-broker setup has three replicas and requires at least two in sync with acks=all.
6. Wait for these checks to pass before runtime deployment. CloudFormation completion establishes infrastructure only. Topic creation is idempotent. Changing an existing topic's partition count, replication, retention or minimum ISR requires a separately reviewed Kafka admin change. User data runs on initial launch. Plan rolling host refreshes for script changes.

For imported brokers configure both referenced secrets as JSON with username, password and ca. Use SYSTEM for a JVM-trusted chain or base64 of PEM for a private trust anchor. Confirm the cluster accepts SASL_SSL with PLAIN, permits the same execution topic and group operations and has hostname-valid certificates. Local Compose retains PLAINTEXT without credentials.

## Verification in an approved AWS account

Use Session Manager on each private host. Avoid printing settings, identity files or secret values.

```sh
sudo systemctl status retryagain.service retryagain-health.timer
sudo journalctl -u retryagain.service -n 30
sudo findmnt /mnt/kafka
sudo docker exec retryagain bash /run/broker/broker.sh check
sudo docker exec -w /tmp retryagain /opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-server BROKER_FQDN:9094 --command-config broker.properties describe --status
sudo docker exec -w /tmp retryagain /opt/kafka/bin/kafka-acls.sh --bootstrap-server BROKER_FQDN:9094 --command-config broker.properties --list
```

Replace BROKER_FQDN with the private DNS name. Verify voter membership, a stable leader, the exact ACLs, matching cluster IDs and all replicas in sync. Verify each worker login from a private task using its own execution role. Test authentication failure and denied writes using disposable test credentials. Check connectivity is denied from unrelated groups. Record broker IDs, volume IDs and the test record offsets without secrets.

CloudWatch RetryAgain/Kafka publishes Ready per broker every minute. Five consecutive missing or unhealthy periods alarm. Check topic replication and settings, disk utilization below 85%, certificate validity beyond 30 days and EC2 status. Connect alarm actions before relying on alerts. Rotate the shared one-year certificate before expiry. Rotation is manual and requires staged trust in all clients and brokers or a coordinated maintenance window. Back up secrets and encrypted disks together.

## Recovery and teardown rehearsal

1. Use an isolated test account and synthetic references. Record acknowledged offsets. Confirm single-broker downtime is acceptable. In replicated clusters keep a quorum and change only one broker at a time.
2. Stop the broker service, check for other users of the volume and unmount it cleanly before detaching. Use a reviewed infrastructure change for the same node in the same AZ, retaining its EBS volume and DNS record. Verify no competing attachment or running writer. Never force a detach or reformat an unrecognized disk.
3. During the simulated outage verify a new write with acks=all succeeds. Allow DNS caches to expire after replacement. Compare metadata and offsets, verify the replacement catches up, then consume the acknowledged references. Require full ISR and healthy metrics before touching another node. If a check fails, stop the rollout, preserve the disk and restore the previous host configuration and matching identity.
4. Stop dependent workers and remove runtime stacks first. Follow [retention and teardown](README.md#cost-and-teardown). Verify cleanup, configured retention and continued availability of imported endpoints. Record retained volumes, snapshots, secrets and remaining costs.

## Encrypted disk first boot

The host checks the attached NVMe serial, partition count, signatures and first MiB before first-time initialization. Encrypted volumes can return nonzero bytes even when fresh. Automatic initialization requires a readable disk, an initial stack in CREATE_IN_PROGRESS, matching CloudFormation stack and logical ID tags, a new encrypted volume without a snapshot, and one /dev/sdf attachment. The host records the attempt before running mkfs.xfs without force. The broker role reads volume metadata in the deployment region and stack status for its own stack. Existing XFS disks bypass initialization.

For recovery outside initial creation, first verify the disk independently. Check the CloudFormation volume ID, creation time, empty snapshot ID, intended EC2 attachment, absence of signatures, mounts and partitions and that this is a newly created, unused data disk. Never approve a previously used, restored, unreadable or unidentified volume. Investigate or replace uncertain disks.

For a verified new disk only, use Session Manager as root to put its exact CloudFormation volume ID (vol-…) on a single line in /run/retryagain-initialize-volume with ownership root and mode 0600. The service retries automatically and consumes the permit before creating XFS. The permit does not override identity, partition, signature or I/O error checks. Verify the mount, topic check, CloudWatch Ready metric and absence of the permit afterwards. An existing XFS volume needs no permit.
