name := "migrator-service"

enablePlugins(JavaAppPackaging, DockerPlugin)

Compile / mainClass  := Some("retryagain.migrator.MigratorMain")
Compile / run / fork := true

libraryDependencies ++= Seq(
  "org.typelevel"   %% "cats-effect"                % "3.7.1",
  "com.typesafe"     % "config"                     % "1.4.3",
  "org.slf4j"        % "slf4j-simple"               % "2.0.17",
  "org.flywaydb"     % "flyway-core"                % "10.20.1",
  "org.flywaydb"     % "flyway-database-postgresql" % "10.20.1",
  "org.postgresql"   % "postgresql"                 % "42.7.5"
)

executableScriptName := "retryagain-migrator"
Docker / dockerRepository := RuntimeImages.repository
Docker / packageName := RuntimeImages.name(executableScriptName.value, "migrator")
Universal / sourceDirectory ~= { original =>
  sys.env.get("RUNTIME_PACKAGE_DIR").map(path => file(path)).getOrElse(original)
}
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false
libraryDependencies += "org.scalikejdbc" %% "scalikejdbc" % "4.3.5"
