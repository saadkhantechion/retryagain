# Scheduled Scala Lambda probe

Run from `scala-services/` on an ARM64 Docker host with Docker Compose, sbt, a JDK, AWS CLI v2, curl and uuidgen.

```sh
./floci-poc/check.sh
```

Floci 2.7.0 needs access to the Docker daemon to launch the Java 21 Lambda container. Use a trusted local Docker host. Compose mounts the Docker socket into Floci and publishes its API on a random loopback port. The CLI uses dummy credentials and the local endpoint. The probe uses the same PostgreSQL 16 and Floci definitions as functional tests. Its Compose override adds Docker socket access and Lambda networking only for this run.

The script packages the Scala 3 handler with its dependencies, creates a fresh probe table and registers a one-minute EventBridge Scheduler schedule. Only the scheduled handler inserts rows. The check reads back each schedule state, waits for a committed row, disables the schedule for 75 seconds, requires an unchanged count and enables the same schedule again. A new row must appear within 105 seconds. The script prints database timestamps in UTC and tears down the temporary stack on exit.

This experiment uses synthetic data. It exercises neither production archive SQL nor the console. It runs separately from the JUnit suite. The probe is excluded from the root sbt aggregate.
