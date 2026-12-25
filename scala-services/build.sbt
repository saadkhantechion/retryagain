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
    acceptanceTests
  )
  .settings(publish / skip := true)

lazy val smithydef   = project
lazy val domain      = project
lazy val contracts   = project.dependsOn(smithydef, domain)
lazy val persistence = project.dependsOn(domain, contracts)
lazy val migrator    = project
lazy val receiver    = project.dependsOn(common, persistence)
lazy val messaging   = project.dependsOn(contracts)
lazy val scheduler   = project.dependsOn(persistence, messaging)
lazy val executor    = project.dependsOn(persistence, messaging)
lazy val common      = project.dependsOn(contracts)
lazy val management  = project.dependsOn(common)
lazy val acceptanceTests = project
  .in(file("acceptance-tests"))
  .dependsOn(migrator % "test->compile", messaging % "test->compile", management % "test->compile")

addCommandAlias("fmt", "; scalafixAll ; scalafmtAll ; scalafmtSbt")
addCommandAlias("fmtc", "; scalafmtCheckAll ; scalafmtSbtCheck ; scalafixAll --check")
addCommandAlias("ftest-all", "acceptanceTests/testOnly cucumber.features.CucumberTestRunner")
addCommandAlias("ftest-coverage", "; clean ; coverage ; compile ; ftest-all ; coverageAggregate ; coverageOff")
