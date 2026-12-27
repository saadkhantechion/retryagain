# RetryAgain · customer installation

This candidate is for internal evaluation. Read [redistribution review](REDISTRIBUTION.md) before sharing it. The package contains five sbt-native-packager Docker build contexts, compiled tenant console, PostgreSQL setup, Compose operations and the OnPrem CDK apps. No SaaS account, Scala or sbt is required. External images and npm packages require network access. Review and pin approved image digests before production use.

## Verify and install

Obtain the archive and expected SHA-256 through a trusted release channel. A checksum detects corruption, but cannot authenticate the publisher. Run `shasum -a 256 -c retryagain-VERSION.tar.gz.sha256` beside the archive, substituting the actual version. Extract into a new directory and run the following there. Use Bash, OpenSSL, Make, shasum and Docker with Compose v2.

```sh
make verify
./retryagain init
./retryagain build
./retryagain db
./retryagain migrate
```

Keep the generated .env private and back it up separately. Configure RETRYAGAIN_AUTH_ISSUER, RETRYAGAIN_AUTH_AUDIENCE and RETRYAGAIN_AUTH_JWKS there for your issuer before starting. The default tenant UUID is 00000000-0000-0000-0000-000000000001. Supply the tenant and scope grants described in [authentication](authentication.md). Environment variables in the invoking shell take precedence over Compose file values. Remove stale overrides before operating a deployment.

Run `./retryagain up` and open http://127.0.0.1:4173. The console proxies /management/ and /transactions. Only loopback is published. Keep this single-host setup on a trusted machine. PostgreSQL and single-node Kafka use local Docker volumes and private Compose networking without transport encryption. Use [AWS deployment](#aws-deployment) for the multi-AZ profile.

## Upgrade and recovery

1. Verify the new archive in a separate directory. Keep the old release. Copy the old .env securely to the new directory. Never run init again for an existing installation. The project name identifies both data volumes. Do not change database passwords just by editing .env.
2. Build the new images with `./retryagain build`. Stop inbound traffic and wait for outstanding callbacks. From the old release run `./retryagain stop` then `./retryagain backup /secure/pre-upgrade.dump`. The parent directory must exist. Restrict access and retain both the dump and its .sha256 file. This is a logical PostgreSQL backup. Preserve credentials and Kafka data separately. Reconcile queue offsets, in-flight attempts and external callback effects before replay.
3. In the new directory run `./retryagain db`, `./retryagain migrate` and then `./retryagain up`. Run the target release's standalone migrator once for all registered tenant schemas. It applies outstanding versions in order. If any tenant fails, leave services stopped. Investigate migration history before retrying. Do not edit applied SQL, clear history or run Flyway clean.
4. Verify console access, callbacks and the recovery history. Keep the old release and backup until validation completes. Use `./retryagain down` to shut down while retaining data volumes. Do not use down -v on customer data.
5. To rehearse recovery, stop writers, then use `./retryagain restore /secure/pre-upgrade.dump recovered`. This verifies the checksum and creates a new database. An existing target is refused. Inspect the result before switching RETRYAGAIN_DATABASE in the matching release's .env to recovered. Run migrate and up from that release. The original database remains available. A failed restore may leave an empty target. Choose a fresh name for the next attempt.
6. This pre-release line still has a mutable V001. Rehearsal uses synthetic future versions. No compatibility claim is made for unrelated earlier development snapshots or legacy public tables. After the release freeze, keep all prior versioned migrations in every supported target. Test against each supported historical database before publishing.

## AWS deployment

Use Node 22, the AWS CLI, Docker Buildx and a bootstrapped AWS account. Use the OnPrem commands in the [infrastructure guide](cdk/README.md) and [runtime runbook](cdk/runtime.md). This bundle ships the two OnPrem apps only. The root Makefile exposes onprem-prerequisite-synth/deploy and onprem-runtime-synth/publish/deploy/migrate. Start with `make onprem-runtime-synth ENV=dev` for offline AWS synthesis. Docker needs npm registry access.

Use separate CONFIG paths for prerequisites and runtime. Preserve the packaged VERSION in imageTag. The bundled publish action copies the staged build contexts and adds POSTGRES_CA in a temporary build directory. Retain the previous immutable ECR tags, previous CDK configuration and console revision. For upgrades stop writers, take and verify an RDS snapshot, preserve broker data and secrets, deploy the new migration task with services paused, run the standalone migrator, then start the new application revision. For database rollback restore the snapshot into a separate instance and validate its endpoint and login references before redirecting services. Check the change set for unexpected database replacement.
