# MS14 runtime rollout

For OnPrem, see [MS21.1 ingress options](onprem/MS21.md) for domain-free CloudFront access. The DNS and certificate instructions below apply to direct ALB modes.

By default each runtime app creates its own CloudWatch dashboard, HTTPS application load balancer, Route 53 alias, ECS cluster, private services and log streams. The platform and OnPrem apps register an independent Flyway task. SaaS tenants use the platform database. OnPrem has no platform dependency.

## Profiles and prerequisites

- Copy the matching dev or prod JSON into a private *.local.json file. Replace all example account, certificate, domain, zone and issuer values. Keep the prerequisite and runtime account, region and environment aligned. Bootstrap CDK and use the root Make targets with a configured AWS CLI, Node 22, Docker Buildx, sbt and Java.
- Deploy prerequisites first. For SaaS deploy platform before tenant. Verify database logins, owner privileges for migrations, tenant grants, [Kafka readiness](kafka.md) and private connectivity to AWS APIs, ECR, S3, public container images and the identity provider. Review prerequisite updates for existing installations, including public subnet publication.
- Use a delegated Route 53 hosted zone. Supply ingress.hostedZoneId and a regional ACM certificate ARN covering the hostname. The platform uses admin.<domain>, the tenant uses *.<domain> and rejects admin, and OnPrem uses the exact domain. The ALB preserves Host for tenant checks. The samples use internet-facing SaaS and internal OnPrem ingress. Review ingress.allowedCidrs carefully, especially for the public platform administration endpoint. An internal ALB needs reachable private routing and an appropriate DNS zone.
- The default placement uses the first two zones in dev and three in prod. Set ingress.subnetIds explicitly for custom placement, especially public ingress in imported networks. For shared networking without platform public subnet publication set network.sharePublicSubnets to false in the tenant prerequisite and select internal placement or explicit public subnets.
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

Check the migration exit status and database grants. Set startServices true and repeat synth and deploy. Use saas-platform-runtime for the same sequence in SaaS, then saas-tenant-runtime without the migration command. Each target requires its own CONFIG. A migration waits for the deployed task and verifies its exit code. Inspect the task ARN if the waiter times out before trying again.

Console-enabled synth builds the corresponding TypeScript app. CDK uploads its content to a revision-specific private S3 prefix. The administration task downloads that revision into a shared volume before starting Nginx. Only the console sidecar serves static files. The ALB forwards API paths to their Scala containers. Management and platform expose a minimal /health to the target groups. This checks HTTP liveness only. Keep old S3 revisions for rollback and budget for retained storage.

## Verification and rollback

1. Check DashboardName in the runtime outputs. View service CPU and memory, request count, load balancer and target 5xx counts, p95 response time and healthy and unhealthy targets. These dashboards are CloudWatch resources. No metrics are expected for paused tasks.
2. Check the ECS service events, task logs and target health. Open the corresponding console over HTTPS, verify issuer and tenant rejection paths and confirm that requests outside the assigned routes receive 404. Confirm tasks are private and only the intended security groups reach the API ports.
3. Run the [MS08 recovery flow](../README.md#recovery-demo) locally with make recovery-demo. In the approved AWS test environment repeat with a disposable tenant, real sender credentials and a reachable test callback. Verify that HTTP 200 alone leaves business success pending, explicit success resolves, timeouts exhaust, and restarts and replay produce no duplicate effects.
4. In the test account apply controlled load and verify target tracking around 65% CPU within the configured bounds. Verify recovery after a failed deployment and check dashboard data and logs. ECS circuit breaker rollback requires a previously successful deployment. Worker task startup alone cannot establish that callbacks are working.
5. For an update use a new immutable imageTag and publish only the changed service, for example `make onprem-runtime-publish SERVICE=management`. Deploy the same profile. Keep startServices true for an active installation. For rollback restore the previous profile and console source revision, synthesize and redeploy. Review schema compatibility before reverting services. A service rollback cannot undo Flyway changes. Back up PostgreSQL before migrations.

The local checks do not exercise live IAM, ECR publication, DNS, certificates, S3 downloads, migrations on RDS, scaling or rollback. Record the test account, region, stack revisions, deployment events and recovery evidence before closing MS14.

### Optional console login

See [Cognito console login](../docs/authentication.md#cognito-console-login) for the auth.cognito runtime JSON, application client setup and first tenant administrator. The stacks consume existing pool settings.
