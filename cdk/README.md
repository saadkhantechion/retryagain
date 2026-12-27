# RetryAgain CDK

Six applications share a locked TypeScript workspace and reusable code in `common/`. Each directory below has its own `src/app.ts` and `config/{dev,prod}.json`.

| Directory | Make target prefix | Responsibility |
| --- | --- | --- |
| saas/platform/prerequisite | saas-platform-prerequisite | Shared VPC and PostgreSQL, platform and migrator resources |
| saas/platform/runtime | saas-platform-runtime | Platform service, platform console storage and migration task |
| saas/tenant/prerequisite | saas-tenant-prerequisite | Shared network and database discovery, Kafka and tenant service resources |
| saas/tenant/runtime | saas-tenant-runtime | Management, receiver, scheduler, executor and tenant console storage |
| onprem/prerequisite | onprem-prerequisite | Independent network, database, Kafka and service resources |
| onprem/runtime | onprem-runtime | Customer services, tenant console storage and migration task |

## Local verification

From the repository root with Node 22 and Docker running, append `-synth` to any prefix. Tests and synthesis use Node 22 in Docker without AWS credentials. The first install needs npm registry access.

```sh
make cdk-test
make saas-platform-prerequisite-synth ENV=dev
make saas-tenant-prerequisite-synth ENV=dev
make saas-platform-runtime-synth ENV=prod
make saas-tenant-runtime-synth ENV=prod
make onprem-prerequisite-synth CONFIG=cdk/onprem/prerequisite/config/existing.example.json
make onprem-runtime-synth ENV=prod
```

Review the assembly under `cdk/cdk.out-<prefix>/`. Each new synth for the same prefix replaces the previous assembly.

## Configuration and deployment

Copy the matching JSON profile to a private `*.local.json` file. ENV defaults to dev. CONFIG accepts absolute or repository-relative paths and takes precedence over ENV, including the environment in the file. Set aws.accountName for identification and tagging, aws.accountId as a 12-digit string and aws.region for the deployment target. Keep secrets in Secrets Manager and supply only references.

For deployment use the same Make prefix with `-deploy CONFIG=/absolute/path/to/profile.local.json`. This requires host Node.js, AWS CLI credentials and a bootstrapped account and region. The wrapper rejects the example account, checks [STS caller identity](https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html) and verifies the single synthesized stack, region and account. Direct CDK CLI deployment bypasses the wrapper.

Keep related profiles in the same account, region and environment. Deploy the SaaS platform prerequisite first, then the tenant prerequisite. Match the tenant zone count to the platform. Each runtime consumes its own [Parameter Store contract](runtime-contract/README.md). OnPrem needs only its own prerequisite. Tear down in reverse dependency order.

Use [tenant runtime](saas/tenant/runtime/config/dev.json) for per-service image tags, enabled flags, [Fargate CPU and memory](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task-cpu-memory-error.html), scaling bounds, identity settings and ingress. Profiles keep startServices false so enabled services have zero desired tasks. Prepare images, database grants, migrations and broker connectivity before startup. Migration task definitions require a separate run. See the [MS14 rollout guide](runtime.md) for image publication, HTTPS, DNS, console assets, migration, CloudWatch dashboards and rollback.

## Customer inputs

Compare [created resources](onprem/prerequisite/config/prod.json) with [imported resources](onprem/prerequisite/config/existing.example.json). Replace each network, postgres or kafka object independently. Platform owns network and postgres for SaaS. [Tenant](saas/tenant/prerequisite/config/dev.json) uses shared mode for these and selects Kafka independently.

- Existing VPCs require ordered zone, subnet and route table IDs. Verify routing, DNS and available addresses.
- Existing PostgreSQL requires endpoint details and migration and application login references. The SaaS platform uses a platform login in place of the application login. Allow the service and worker groups as applicable and the shared SaaS database client group and require TLS.
- Existing Kafka requires brokers and separate producer and consumer secret references. Verify private connectivity and listener permissions.

Imports leave the existing database, Kafka and VPC routing configuration under customer control. The stack creates security groups in the selected VPC. When mixing a new VPC with existing endpoints, arrange private connectivity, DNS and ingress rules separately. Keep credentials in the deployment region and account. Customer-managed encryption keys need appropriate key policies and scoped decrypt grants before use. Verify access before runtime rollout.

## Created resources

| Setting | dev | prod |
| --- | --- | --- |
| Availability zones | 2 | 3 |
| NAT gateways | 1 | 3 |
| PostgreSQL 16 | db.t4g.micro, 20 GiB, single AZ | db.t4g.medium, 100 GiB, Multi-AZ |
| Automated backup retention | 1 day | 14 days |
| Kafka hosts | 1 t3.small | 3 m6i.large across 3 zones |
| Encrypted broker data per host | 30 GiB gp3 | 200 GiB gp3 |
| Component log retention | 1 week | 3 months |

These are initial sizing assumptions for validation. The generated VPC uses 10.42.0.0/16. Each zone has public, private egress and isolated data subnets. Run tasks without public IPs. Service and worker groups and the shared SaaS database client group can reach the generated database on 5432. The workers can reach broker port 9094. Broker-to-broker traffic also uses 9095. The stack creates no public API ingress. Review default outbound access for customer callback and identity-provider requirements before rollout.

## Database and credentials

New RDS instances enforce TLS and use [RDS-managed owner credentials](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-secrets-manager.html). The owner secret is excluded from all application and migration execution roles. The generated login secrets contain username and password. Generating secrets does not create PostgreSQL users or grant SQL privileges.

Before running Flyway, a database administrator must provision the separate logins from the secret references. Give the migration login ownership and schema creation permissions, grant the application login registry lookup and business DML rights, and scope the optional platform login to registry administration, migration readiness checks and queued publication reset. Include grants for future schemas. Test these grants with the packaged services in MS14. Configure certificate validation with the RDS trust bundle. Keep owner credentials outside the application environment.

## Kafka hosting

Both stages use self-managed EC2 infrastructure for the internal execution topic. Customer callback clusters remain independently configured. Each private Amazon Linux 2023 host uses IMDSv2, an encrypted root disk, a separately attached encrypted data volume, private DNS, an SSM instance profile and an EC2 status alarm. Connect alarm notifications separately. The BrokerAmi parameter resolves an SSM AMI path. Pin a tested image parameter before production updates and review replacements one host at a time.

[Kafka operations and acceptance checks](kafka.md) cover the systemd bootstrap, authenticated KRaft quorum, topic ACLs, CloudWatch readiness, disk reuse and manual certificate rotation. Run `make kafka-test` for isolated development and production topology tests. Verify AWS connectivity, EBS attachment and recovery in an approved account before rollout. Imported Kafka credentials must include username, password and ca as described in the runbook.

## Cost and teardown

Budget for running RDS and EC2 instances, NAT hours and processed data, public IPv4 addresses, EBS, private DNS, logs, alarms, secrets, ECR storage, backups and cross-zone traffic. Production adds redundant compute and NAT. Use the chosen region and traffic assumptions in the [AWS Pricing Calculator](https://calculator.aws/) before deployment. Stopping application tasks leaves these costs in place.

Remove dependent runtime services before tearing down prerequisites. Dev is disposable. Deleting the dev stack removes its database, generated secrets, broker disks, log groups and repositories, including images. Back up any needed data first.

Production enables stack termination protection and RDS deletion protection. Before an approved teardown, stop writes, verify restorable backups and record volume IDs, secret references and network mappings. Plan RDS protection changes explicitly. A permitted database deletion requests a final snapshot. Production retains broker data volumes, generated login secrets, log groups and repositories. RDS manages its own owner secret lifecycle. Retained resources and snapshots can continue to incur charges and require deliberate recovery or disposal. Recreating the stack does not automatically adopt them. Imported endpoints remain in place.
