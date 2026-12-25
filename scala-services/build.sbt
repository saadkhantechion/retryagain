ThisBuild / scalaVersion := "3.10.1"

lazy val root = project.in(file("."))
  .aggregate(smithydef, common, domain, contracts, persistence, migrator, receiver,
    messaging, scheduler, executor, management, acceptanceTests)
  .settings(publish / skip := true)

lazy val smithydef = project
lazy val domain = project
lazy val contracts = project.dependsOn(smithydef, domain)
lazy val persistence = project.dependsOn(domain, contracts)
lazy val migrator = project
lazy val receiver = project.dependsOn(contracts, persistence, migrator)
lazy val messaging = project.dependsOn(contracts)
lazy val scheduler = project.dependsOn(persistence, messaging)
lazy val executor = project.dependsOn(persistence, messaging)
lazy val common = project.dependsOn(contracts)
lazy val management = project.dependsOn(common, migrator)
lazy val acceptanceTests = project.in(file("acceptance-tests")).dependsOn(messaging % "test->compile", management % "test->compile")


addCommandAlias("ftest-all","acceptanceTests/testOnly cucumber.features.CucumberTestRunner")