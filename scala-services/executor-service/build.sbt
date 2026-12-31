name := "executor-service"

libraryDependencies += "org.typelevel" %% "cats-effect" % "3.7.1"

enablePlugins(JavaAppPackaging, DockerPlugin)
Compile / mainClass  := Some("retryagain.executor.ExecutorMain")
Compile / run / fork := true
executableScriptName := "retryagain-executor"
Docker / dockerRepository := RuntimeImages.repository
Docker / packageName := RuntimeImages.name(executableScriptName.value, "executor")
Universal / sourceDirectory ~= { original =>
  sys.env.get("RUNTIME_PACKAGE_DIR").map(path => file(path)).getOrElse(original)
}
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false

libraryDependencies += "org.slf4j" % "slf4j-simple" % "2.0.17"
