name := "receiver-service"

enablePlugins(JavaAppPackaging, DockerPlugin)

Compile / mainClass  := Some("retryagain.receiver.ReceiverMain")
Compile / run / fork := true

libraryDependencies ++= Seq(
  "org.typelevel"                %% "cats-effect"         % "3.7.1",
  "org.slf4j"                     % "slf4j-simple"        % "2.0.17",
  "com.disneystreaming.smithy4s" %% "smithy4s-http4s"     % smithy4sVersion.value,
  "org.http4s"                   %% "http4s-ember-server" % "0.23.39",
  "org.http4s"                   %% "http4s-ember-client" % "0.23.39"
)

executableScriptName := "retryagain-receiver"
Docker / packageName := executableScriptName.value
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false
dockerExposedPorts   := Seq(8080)
