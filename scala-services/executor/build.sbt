name := "executor"

libraryDependencies += "org.typelevel" %% "cats-effect" % "3.7.1"

enablePlugins(JavaAppPackaging, DockerPlugin)
Compile / mainClass  := Some("retryagain.executor.ExecutorMain")
Compile / run / fork := true
executableScriptName := "retryagain-executor"
Docker / packageName := executableScriptName.value
Docker / version     := "local"
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false

libraryDependencies ++= Seq(
  "org.slf4j"              % "slf4j-simple" % "2.0.17",
  "software.amazon.awssdk" % "kinesis"      % "2.31.78",
  "software.amazon.awssdk" % "sts"          % "2.31.78"
)
