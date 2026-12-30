name := "scheduler-service"

enablePlugins(JavaAppPackaging, DockerPlugin)

Compile / mainClass  := Some("retryagain.scheduler.SchedulerMain")
Compile / run / fork := true

libraryDependencies += "org.slf4j" % "slf4j-simple" % "2.0.17"

executableScriptName := "retryagain-scheduler"
Docker / packageName := executableScriptName.value
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false
