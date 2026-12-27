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
    messaging,
    scheduler,
    executor,
    management,
    platform,
    acceptanceTests
  )
  .settings(publish / skip := true)

lazy val smithydef   = project
lazy val domain      = project
lazy val contracts   = project.dependsOn(smithydef, domain)
lazy val persistence = project.dependsOn(domain, contracts)
lazy val migrator    = project.dependsOn(domain)
lazy val receiver    = project.dependsOn(common % "compile->compile;test->test")
lazy val messaging   = project.dependsOn(contracts)
lazy val scheduler   = project.dependsOn(common, messaging)
lazy val executor    = project.dependsOn(common, messaging)
lazy val common      = project.dependsOn(contracts)
lazy val platform = project.dependsOn(common)
lazy val management  = project.dependsOn(common)
lazy val acceptanceTests = project
  .in(file("acceptance-tests"))
  .dependsOn(
    common     % "test->test",
    migrator   % "test->compile",
    messaging  % "test->compile",
    executor   % "test->compile",
    platform % "test->compile",
    management % "test->compile",
    receiver   % "test->compile",
    scheduler  % "test->compile"
  )

addCommandAlias("fmt", "; scalafixAll ; scalafmtAll ; scalafmtSbt")
addCommandAlias("fmtc", "; scalafmtCheckAll ; scalafmtSbtCheck ; scalafixAll --check")
addCommandAlias("ftest-all", "acceptanceTests/testOnly cucumber.features.CucumberTestRunner")
addCommandAlias("ftest-coverage", "; clean ; coverage ; compile ; ftest-all ; coverageAggregate ; coverageOff")
