name := "bulk-retry-worker-service"

enablePlugins(JavaAppPackaging, DockerPlugin)
Compile / mainClass  := Some("retryagain.bulk.BulkRetryMain")
Compile / run / fork := true
executableScriptName := "retryagain-bulk-retry-worker"
Docker / dockerRepository := RuntimeImages.repository
Docker / packageName := RuntimeImages.name(executableScriptName.value, "bulkretryworker")
Universal / sourceDirectory ~= { original =>
  sys.env.get("RUNTIME_PACKAGE_DIR").map(path => file(path)).getOrElse(original)
}
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false

libraryDependencies ++= Seq(
  "com.github.fd4s" %% "fs2-kafka" % "3.6.0",
  "org.slf4j" % "slf4j-simple" % "2.0.17"
)
