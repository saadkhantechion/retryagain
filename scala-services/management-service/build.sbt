name := "management-service"

enablePlugins(JavaAppPackaging, DockerPlugin)

Compile / mainClass  := Some("retryagain.management.ManagementMain")
Compile / run / fork := true

libraryDependencies ++= Seq(
  "software.amazon.awssdk" % "scheduler" % "2.31.78",
  "software.amazon.awssdk" % "lambda" % "2.31.78",
  "org.typelevel"                %% "cats-effect"         % "3.7.1",
  "org.slf4j"                     % "slf4j-simple"        % "2.0.17",
  "com.disneystreaming.smithy4s" %% "smithy4s-http4s"     % smithy4sVersion.value,
  "org.http4s"                   %% "http4s-ember-server" % "0.23.39"
)

executableScriptName := "retryagain-management"
Docker / dockerRepository := RuntimeImages.repository
Docker / packageName := RuntimeImages.name(executableScriptName.value, "management")
Universal / sourceDirectory ~= { original =>
  sys.env.get("RUNTIME_PACKAGE_DIR").map(path => file(path)).getOrElse(original)
}
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false
dockerExposedPorts   := Seq(8081)
