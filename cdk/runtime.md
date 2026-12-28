# MS14 runtime rollout

For OnPrem, see [MS21.1 ingress options](MS21.md) for domain-free CloudFront access. The DNS and certificate instructions below apply to direct ALB modes.

The runtime owns monitoring, ingress, ECS services, console and standalone migration task.

## Profiles and prerequisites

- Copy the matching dev or prod JSON into a private *.local.json file. Replace all example account, certificate, domain, zone and issuer values. Keep the prerequisite and runtime account, region and environment aligned. Bootstrap CDK and use the root Make targets with a configured AWS CLI, Node 22, Docker Buildx, sbt and Java.
- Deploy prerequisites first. Verify database logins, owner privileges for migrations, database grants, [Kafka readiness](kafka.md) and private connectivity to AWS APIs, ECR, S3, public container images and the identity provider. Review prerequisite updates for existing installations, including public subnet publication.
- Direct ALB modes require a Route 53 zone and regional ACM certificate matching the hostname.
- Configure ingress.subnetIds for custom placement in imported networks.
- Use a trusted [PostgreSQL root certificate bundle](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.SSL.html) in POSTGRES_CA. Only public CA certificates belong in this file. The publish action stages it in conf/postgres-ca.pem through sbt-native-packager and pushes linux/amd64 images to the prerequisite's ECR repositories. All JDBC clients use verify-full. Rotate the bundle by publishing new image tags.

## First installation

The following example uses an OnPrem profile. Review the profile and change set before making AWS changes. Keep startServices false during initial provisioning. This still creates billable resources and DNS records.

```sh
export CONFIG=/absolute/path/onprem-dev.local.json
export POSTGRES_CA=/absolute/path/postgres-ca.pem
make onprem-runtime-synth
make onprem-runtime-publish
make onprem-runtime-deploy
make onprem-runtime-migrate
```

Verify migration and grants. Set startServices true and repeat synthesis and deployment.

Console-enabled synthesis builds retry-console. The management task serves assets through a separate Nginx container.

## Verification and rollback

1. Check DashboardName in the runtime outputs. View service CPU and memory, request count, load balancer and target 5xx counts, p95 response time and healthy and unhealthy targets. These dashboards are CloudWatch resources. No metrics are expected for paused tasks.
2. Verify task health, console access and sender authorization.
3. Verify submission, retries and acknowledgment with a synthetic destination.
4. In the test account apply controlled load and verify target tracking around 65% CPU within the configured bounds. Verify recovery after a failed deployment and check dashboard data and logs. ECS circuit breaker rollback requires a previously successful deployment. Worker task startup alone cannot establish that callbacks are working.
5. For an update use a new immutable imageTag and publish only the changed service, for example `make onprem-runtime-publish SERVICE=management`. Deploy the same profile. Keep startServices true for an active installation. For rollback restore the previous profile and console source revision, synthesize and redeploy. Review schema compatibility before reverting services. A service rollback cannot undo Flyway changes. Back up PostgreSQL before migrations.

The local checks do not exercise live IAM, ECR publication, DNS, certificates, S3 downloads, migrations on RDS, scaling or rollback. Record the test account, region, stack revisions, deployment events and recovery evidence before closing MS14.

### Optional console login

See [Cognito console login](../docs/authentication.md#cognito-console-login) for the auth.cognito runtime JSON, application client setup and first administrator. The stacks consume existing pool settings.
