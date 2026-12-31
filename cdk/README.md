# RetryAgain platform deployment

One pod is an independent installation with two CloudFormation stacks. Deploy foundation first. Release services by updating runtime alone.

| App | Stack for POD_NAME=alpha | Resource example | Responsibility |
| --- | --- | --- | --- |
| foundation | qtxl-alpha-foundation | qtxl-alpha-fdt-postgres | VPC, PostgreSQL, Kafka, ECR, IAM, security groups and service logs |
| runtime | qtxl-alpha-runtime | qtxl-alpha-rt-receiver | ECS services, image versions, console, identity, ingress, dashboard and standalone Flyway task |

Use a unique `POD_NAME` of 1–15 lowercase letters, digits or hyphens. Start with a letter, end with a letter or digit and avoid consecutive hyphens. Shared helpers in `common/` prefix physical names with `qtxl-${POD_NAME}-fdt-` or `qtxl-${POD_NAME}-rt-` and apply Name tags where supported. AWS-generated IDs and imported resources keep their identities. Runtime reads [Parameter Store values](runtime-contract/README.md) from its own foundation.

## Configure and synthesize

Use Node 22 and npm from the repository root. The wrapper installs pinned dependencies on first use. Both apps read [config.json](config.json).

- `shared` sets AWS region, account label, optional bootstrap qualifier and tags. Set `protectData` to enable stack termination protection, snapshots and retention. Set `highAvailability` for three-zone validation, redundant NAT, Multi-AZ PostgreSQL with deletion protection and at least seven backup days, and replicated Kafka. Configure the corresponding sizes explicitly.
- `foundation` defines the network, database and Kafka settings. Defaults create two zones, one NAT gateway, one PostgreSQL instance and one broker. These incur charges even with tasks stopped.
- `runtime` sets service sizing, archive Lambda sizing, migration task, identity and ingress. CloudFront requires us-east-1. Replace the documentation CIDR with an approved public IPv4 /32. WAF blocks other clients. See [ingress options](MS21.md). Keep credentials in Secrets Manager and keep private settings out of commits.

For a repeat deployment, recover the existing qualifier from the bootstrap stack’s Qualifier parameter and set `shared.aws.bootstrapQualifier`. Verify `runtime.ingress.allowedCidrs` against the approved viewer IP before deploying. The sample CIDR blocks real viewers.

```sh
export POD_NAME=alpha
make cdk-test
make foundation-synth
make runtime-synth VERSION=20261230_1430_a1b2c3d
```

Inspect `cdk/generated/cdk.out-${POD_NAME}-{foundation,runtime}/`. Offline synthesis uses a sample account when AWS_ACCOUNT_ID is absent. Supply the real ID for account-bound inputs such as certificate ARNs.

## Deploy

Both create targets default to CDK's `broadening` approval mode. To skip the CDK approval prompt for one deployment, use `make cdk-foundation-create CDK_REQUIRE_APPROVAL=never` or `make cdk-runtime-create VERSION="$VERSION" CDK_REQUIRE_APPROVAL=never`. Review security changes before using this option.

Select a bootstrapped account with AWS CLI credentials. Deployment resolves the account via STS and rejects a conflicting explicit ID. The wrapper verifies stack name, account and region before deploying.

```sh
export AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
make cdk-preflight
make cdk-foundation-create
# For managed brokers, wait for the KafkaReady signal before building.
make runtime-build
# Substitute the VERSION printed by the build.
make cdk-runtime-create VERSION=20261230_1430_a1b2c3d
```

On initial creation with EC2 Kafka, foundation waits up to 25 minutes after volume attachment for topic setup, full in-sync replication and current producer and consumer credentials. See [broker initialization](kafka.md#encrypted-disk-first-boot). Runtime deployment requires secretsmanager:DescribeSecret to verify AWSCURRENT for enabled Kafka clients before submitting the change set. CloudFront waits for the private origin to reach Deployed before associating the distribution.

Update foundation before the first build to provision the console repository and grant the management execution role pull access. The build uses UTC and the short Git SHA to tag all images once. Bash publishes the console first and calls sbt-native-packager’s `Docker/publish` for the Scala modules. It prints VERSION after verifying the ECR tags. See [runtime rollout](runtime.md) for automatic migrations, archive Lambda and service checks.

**Existing installations** — New stack names create separate installations. Renaming physical resources can require replacement. Review change sets, inventory existing resources, back up data and plan imports or migration before switching traffic. Never assume a new pod adopts the previous database or broker disks.

## Customer inputs

Set `mode` to `existing` independently for network, postgres or kafka and supply the matching fields in [the schema](common/config.ts). Remove create-only fields.

- Existing VPCs require ordered zone, subnet and route table IDs. Verify routing, DNS and available addresses.
- Existing PostgreSQL requires endpoint details and separate migration and application login references.
- Existing Kafka requires brokers and separate producer and consumer secret references. Verify private connectivity and listener permissions.

Imports leave the existing database, Kafka and VPC routing configuration under customer control. The stack creates security groups in the selected VPC. When mixing a new VPC with existing endpoints, arrange private connectivity, DNS and ingress rules separately. Keep credentials in the deployment region and account. Customer-managed encryption keys need appropriate key policies and scoped decrypt grants before use. Verify access before runtime rollout.

## Database and credentials

New RDS instances enforce TLS and use [RDS-managed owner credentials](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-secrets-manager.html). The owner secret is excluded from all application and migration execution roles. A private setup task uses a dedicated execution role to create missing logins. A standalone Flyway task connects as ra_migrator and applies ra_app grants after successful migration. Imported databases require customer-managed logins and grants. Both cases run Flyway before ECS services or archive Lambda roll out.

## Kafka hosting

The default uses self-managed EC2 infrastructure for the internal execution topic. Customer callback clusters remain independently configured. Each private Amazon Linux 2023 host uses IMDSv2, an encrypted root disk, a separately attached encrypted data volume, private DNS, an SSM instance profile and an EC2 status alarm. Connect alarm notifications separately. The BrokerAmi parameter resolves an SSM AMI path. Pin a tested image parameter before production updates and review replacements one host at a time.

[Kafka operations and acceptance checks](kafka.md) cover the systemd bootstrap, authenticated KRaft quorum, topic ACLs, CloudWatch readiness, disk reuse and manual certificate rotation. Run `make kafka-test` for isolated development and production topology tests. Verify AWS connectivity, EBS attachment and recovery in an approved account before rollout. Imported Kafka credentials must include username, password and ca as described in the runbook.

The create targets update an existing stack in place when CloudFormation permits it. Review the change set for resource replacements.

## Cost and teardown

Use the same AWS profile, region and POD_NAME as creation. Neither destroy command needs VERSION. Each waits for deletion to complete. Skip the runtime command if only foundation exists.

```sh
make cdk-runtime-destroy POD_NAME=alpha
make cdk-foundation-destroy POD_NAME=alpha
```

`cdk-runtim-destroy` is an alias for `cdk-runtime-destroy`. Foundation destruction is blocked while the pod has a runtime stack.

Remove runtime before foundation after validating backups. With protection disabled, deletion can destroy the database, broker disks, repositories, logs and secrets. Inventory retained Cognito pools, snapshots and other retained resources for continuing charges.
