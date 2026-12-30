# Cucumber tests

The [Cucumber features](src/test/resources/cucumber/features) describe observable behavior across RetryAgain modules. The [JUnit runner](src/test/scala/cucumber/features/CucumberTestRunner.scala) resets the test schema and invokes the [migrator](../migrator-service/README.md) before scenarios run.

Run `./build.sh` from `scala-services/` with `CUCUMBER_FEATURES` set to the features you intend to exercise. The script starts an isolated PostgreSQL database with Docker Compose and removes it afterward. HTTP scenarios exercise routes in memory.

Seed prior state in Given steps, perform one action in When and verify the result in Then. For management requests, construct the registry and http4s request in When and invoke the routes directly.

## Example

The [archive scenarios](src/test/resources/cucumber/features/Archive.feature) exercise the batch repository directly against PostgreSQL. The [step definitions](src/test/scala/cucumber/features/ArchiveSteps.scala) seed retry history, process one batch and check the stored results without starting the polling loop.

```sh
CUCUMBER_FEATURES=classpath:cucumber/features/Archive.feature ./build.sh
```
