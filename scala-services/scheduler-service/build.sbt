name := "scheduler-service"

enablePlugins(JavaAppPackaging, DockerPlugin)

Compile / mainClass  := Some("retryagain.scheduler.SchedulerMain")
Compile / run / fork := true

libraryDependencies += "org.slf4j" % "slf4j-simple" % "2.0.17"

executableScriptName := "retryagain-scheduler"
Docker / dockerRepository := RuntimeImages.repository
Docker / packageName := RuntimeImages.name(executableScriptName.value, "scheduler")
Universal / sourceDirectory ~= { original =>
  sys.env.get("RUNTIME_PACKAGE_DIR").map(path => file(path)).getOrElse(original)
}
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false
