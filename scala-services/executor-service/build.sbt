name := "executor-service"

libraryDependencies += "org.typelevel" %% "cats-effect" % "3.7.1"

enablePlugins(JavaAppPackaging, DockerPlugin)
Compile / mainClass  := Some("retryagain.executor.ExecutorMain")
Compile / run / fork := true
executableScriptName := "retryagain-executor"
Docker / packageName := executableScriptName.value
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false

libraryDependencies += "org.slf4j" % "slf4j-simple" % "2.0.17"
