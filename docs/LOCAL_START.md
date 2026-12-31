# Run RetryAgain locally

Run all commands from the repository root. The [local Compose stack](../local-compose.yaml) includes the Scala services, management console, PostgreSQL, Kafka, Floci and demo helpers. You can run it without an AWS account or an external callback endpoint.

## Prerequisites

Install Git, Make, Bash, Python 3, a JDK, sbt and Docker with Compose v2 supporting `--wait`. See [the SDKMAN configuration](../scala-services/.sdkmanrc) for Java and sbt versions. The console builds inside a Node container.

Start Docker and leave `RETRYAGAIN_AUTH_*` variables unset for demo authentication. Use synthetic data on a trusted development machine.

## First run

```bash
make local-up
make local-ps
make local-token
```

The first run downloads dependencies, builds images and runs Flyway migrations. Check the service status, then open the [management console](http://localhost:4173) and paste the **operator token**. The **sender token** is for submitting transactions. Tokens expire after 15 minutes. Run `make local-token` again to display the current operator token.

To verify the retry flow, run the HTTP demo and check the console for a **Passed** transaction.

```bash
make local-http-demo
```

## Manage the platform

| Command | Purpose |
| --- | --- |
| `make local-build` | Build all service images and the console. |
| `make local-up` | Build and start the full stack. |
| `make local-ps` | Show service status and health. |
| `make local-token` | Display the current operator token. |
| `make api-docs` | Serve [Swagger UI](http://localhost:8090) while the stack is running. |
| `make local-down` | Stop the stack and preserve data volumes. |
| `make help` | List all available Make targets. |

## Run demo scenarios

With the platform running, choose a scenario to exercise.

```bash
make local-http-demo    # HTTP callback and automatic success acknowledgment
make local-demo         # Three no-op attempts ending in EXHAUSTED
make local-kafka-demo   # Kafka submission and success acknowledgment
make local-bulk-demo    # Bulk retries, throttling, pause and resume
```

## Rebuild and restart one service

Run the command for the service you changed.

```bash
make local-update SERVICE=retry-console
make local-update SERVICE=retry-mgmt-service
make local-update SERVICE=retry-receiver
make local-update SERVICE=kafka-receiver
make local-update SERVICE=bulk-retry-worker
make local-update SERVICE=archive
make local-update SERVICE=scheduler
make local-update SERVICE=executor
```

## Shut down

```bash
make local-down
```

Run `make local-up` again to restart with the saved data.

## Recover from a V001 checksum mismatch

If the migrator exits with `Migration checksum mismatch for migration version 001`, the saved database was initialized with a different pre-release schema. Rebuilding images keeps that database. A Flyway repair alone would change the recorded checksum without applying missing schema changes.

To keep the old data and start a separate demo, run `make local-down` **before** switching projects. In the repository root, add or update this line in the ignored `.env` file, choosing an unused project name.

```dotenv
LOCAL_STACK_NAME=retryagain-local-fresh
```

Run `make local-up` and `make local-http-demo`. The new project has its own PostgreSQL, Kafka and client volumes. To return to the old data, run `make local-down`, restore the previous setting (unset defaults to `retryagain-local`) and start a checkout whose V001 matches that database.
