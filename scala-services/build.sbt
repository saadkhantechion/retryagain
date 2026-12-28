ThisBuild / scalaVersion := "3.10.1"

ThisBuild / semanticdbEnabled := true
lazy val root = project
  .in(file("."))
  .aggregate(
    smithydef,
    common,
    domain,
    contracts,
    persistence,
    migrator,
    receiver,
    kafkaReceiver,
    bulkRetryWorker,
    messaging,
    scheduler,
    callbackTransport,
    executor,
    management,
    acceptanceTests
  )
  .settings(name := "retry-backend", publish / skip := true)

lazy val smithydef   = project
lazy val domain      = project
lazy val contracts   = project.dependsOn(smithydef, domain)
lazy val persistence = project.dependsOn(domain, contracts)
lazy val migrator    = project.dependsOn(domain)
lazy val bulkRetryWorker = project.in(file("bulk-retry-worker")).dependsOn(common, messaging)
lazy val kafkaReceiver = project.in(file("kafka-receiver")).dependsOn(common, messaging)
lazy val receiver    = project.dependsOn(messaging, common % "compile->compile;test->test")
lazy val messaging   = project.dependsOn(contracts)
lazy val scheduler   = project.dependsOn(common, messaging)
lazy val callbackTransport = project.in(file("callback-transport")).dependsOn(common, messaging)
lazy val executor    = project.dependsOn(callbackTransport)
lazy val common      = project.dependsOn(contracts)
lazy val management  = project.dependsOn(callbackTransport)
lazy val acceptanceTests = project
  .in(file("acceptance-tests"))
  .dependsOn(
    common     % "test->test",
    migrator   % "test->compile",
    messaging  % "test->compile",
    executor   % "test->compile",
    management % "test->compile",
    bulkRetryWorker % "test->compile",
    kafkaReceiver % "test->compile",
    receiver   % "test->compile",
    scheduler  % "test->compile"
  )

addCommandAlias("fmt", "; scalafixAll ; scalafmtAll ; scalafmtSbt")
addCommandAlias("fmtc", "; scalafmtCheckAll ; scalafmtSbtCheck ; scalafixAll --check")
addCommandAlias("ftest-all", "acceptanceTests/testOnly cucumber.features.CucumberTestRunner")
addCommandAlias("ftest-coverage", "; clean ; coverage ; compile ; ftest-all ; coverageAggregate ; coverageOff")
