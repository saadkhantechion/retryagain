# MS14 runtime rollout

See [MS21.1 ingress options](MS21.md) for domain-free CloudFront access. The DNS and certificate instructions below apply to direct ALB modes.

The runtime owns monitoring, ingress, ECS services, console and standalone migration task.

## Configuration

- Edit [config.json](config.json) and follow [foundation setup](README.md). Use Bash, jq, curl, the AWS CLI, Docker with BuildKit, sbt and Java for image publication.
- Deploy foundation first. Verify [Kafka readiness](kafka.md) and private connectivity to AWS APIs, ECR, S3, public container images and the identity provider. Review foundation updates for existing installations, including public subnet publication.
- Direct ALB modes require a Route 53 zone and regional ACM certificate matching the hostname.
- Configure ingress.subnetIds for custom placement in imported networks.
- The build downloads the regional RDS CA bundle over HTTPS. To override, set a trusted [PostgreSQL root certificate bundle](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.SSL.html) in POSTGRES_CA. Only public CA certificates belong in this file. The publish action stages it in conf/postgres-ca.pem through sbt-native-packager and pushes linux/amd64 images to the foundation's ECR repositories. All JDBC clients use verify-full. Rotate the bundle by publishing new image tags.

## First installation

Run from the repository root with the same AWS profile and pod used for foundation.

```sh
export POD_NAME=alpha
make runtime-build
# Copy the VERSION line from the build, for example
export VERSION=20261230_1430_a1b2c3d
make runtime-synth
make cdk-runtime-create
```

Update foundation once to add `qtxl-${POD_NAME}-fdt-consoleimages` and its pull permission. The build checks all expected repositories before publishing. When enabled, the console is built first from the repository root using `retry-console/Dockerfile`. The image contains the static files and runs Nginx on port 80. The management task pulls it directly from ECR.

`scripts/runtime-build.sh` verifies the caller account, exports `DOCKER_REPOSITORY`, logs in once and calls the selected `<module>Service/Docker/publish` targets from `scala-services/`. The Scala modules use their existing local names when the repository variable is unset. The extracted customer release uses its bundled native-packager stages and compiled console without requiring sbt.

The build exports a single UTC `yyyymmdd_hhmm_shortGitSHA` version to sbt. Build from a clean revision for reproducibility. Rebuilding the same commit in the same minute collides with immutable ECR tags. Deployment checks that every required image exists before it submits the change set.

A CloudFormation custom resource launches private Fargate jobs in order. For managed PostgreSQL the setup job creates missing database logins. The standalone migrator runs Flyway and applies the application grants. Imported PostgreSQL runs only Flyway. A nonzero exit or timeout blocks ECS and Lambda rollout. Inspect the migration runner and migrator logs before retrying. CloudFormation rollback cannot undo SQL migrations.

Management, receiver, scheduler and executor run as ECS services. The Java 21 archive Lambda uses the same image version and runs in private subnets. Management can invoke it directly and manage the pod-specific EventBridge schedule. Configure the schedule from the console when ready. Local Compose retains the polling worker.

Runtime synthesis only references the configured images. No local console build or asset bucket is required.

## Verification and rollback

1. Check DashboardName in the runtime outputs. View service CPU and memory, request count, load balancer and target 5xx counts, p95 response time and healthy and unhealthy targets. These dashboards are CloudWatch resources. No metrics are expected for paused tasks.
2. Verify task health, console access and sender authorization.
3. Verify submission, retries and acknowledgment with a synthetic destination.
4. In the test account apply controlled load and verify target tracking around 65% CPU within the configured bounds. Verify recovery after a failed deployment and check dashboard data and logs. ECS circuit breaker rollback requires a previously successful deployment. Worker task startup alone cannot establish that callbacks are working.
5. For an update build a new version and deploy it. For rollback deploy a prior VERSION that includes the console image after reviewing schema compatibility. Back up PostgreSQL first.

The local checks do not exercise live IAM, ECR publication, DNS, certificates, console delivery, migrations on RDS, scaling or rollback. Record the test account, region, stack revisions, deployment events and recovery evidence before closing MS14.

### Optional console login

See [Cognito console login](../docs/authentication.md#cognito-console-login) for the auth.cognito runtime JSON, application client setup and first administrator. The stacks consume existing pool settings.
