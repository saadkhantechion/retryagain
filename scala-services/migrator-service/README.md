# Database migrator

This standalone Flyway job prepares the PostgreSQL schema before application services start. Run it as a deployment step. The [acceptance test runner](../cucumber-tests/README.md) also invokes the migrator after resetting its test schema.

Until the first production release, put schema changes in [V001__registration.sql](src/main/resources/db/migration/V001__registration.sql). At release, freeze that baseline and use new versioned migrations for subsequent changes.

## Runtime

The process exits after applying pending migrations. Wait for a zero exit code before starting the APIs and workers. A failed migration blocks startup until the database issue is resolved.

[MigratorMain](src/main/scala/retryagain/migrator/MigratorMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt migratorService/compile` to compile this module.
