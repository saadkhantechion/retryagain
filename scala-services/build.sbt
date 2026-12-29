ThisBuild / scalaVersion := "3.10.1"

ThisBuild / semanticdbEnabled := true
lazy val root = project
  .in(file("."))
  .aggregate(
    smithydef,
    common,
    migratorService,
    receiverService,
    kafkaReceiverService,
    bulkRetryWorkerService,
    schedulerService,
    executorService,
    managementService,
    acceptanceTests
  )
  .settings(name := "retry-backend", publish / skip := true)

lazy val smithydef              = project
lazy val common                 = project.dependsOn(smithydef)
lazy val migratorService        = project.in(file("migrator-service"))
lazy val bulkRetryWorkerService = project.in(file("bulk-retry-worker-service"))
  .dependsOn(common)
lazy val kafkaReceiverService   = project.in(file("kafka-receiver-service"))
  .dependsOn(common)
lazy val receiverService        = project.in(file("receiver-service"))
  .dependsOn(common % "compile->compile;test->test")
lazy val schedulerService       = project.in(file("scheduler-service"))
  .dependsOn(common)
lazy val executorService        = project.in(file("executor-service"))
  .dependsOn(common)
lazy val managementService      = project.in(file("management-service"))
  .dependsOn(common)
lazy val acceptanceTests        = project
  .in(file("acceptance-tests"))
  .dependsOn(
    common                 % "test->test",
    migratorService        % "test->compile",
    executorService        % "test->compile",
    managementService      % "test->compile",
    bulkRetryWorkerService % "test->compile",
    kafkaReceiverService   % "test->compile",
    receiverService        % "test->compile",
    schedulerService       % "test->compile"
  )

addCommandAlias("fmt", "; scalafixAll ; scalafmtAll ; scalafmtSbt")
addCommandAlias("fmtc", "; scalafmtCheckAll ; scalafmtSbtCheck ; scalafixAll --check")
addCommandAlias("ftest-all", "acceptanceTests/testOnly cucumber.features.CucumberTestRunner")
addCommandAlias("ftest-coverage", "; clean ; coverage ; compile ; ftest-all ; coverageAggregate ; coverageOff")
