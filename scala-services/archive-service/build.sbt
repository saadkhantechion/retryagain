name := "archive-service"

enablePlugins(JavaAppPackaging, DockerPlugin)
Compile / mainClass  := Some("retryagain.archive.ArchiveMain")
Compile / run / fork := true
executableScriptName := "retryagain-archive"
Docker / dockerRepository := RuntimeImages.repository
Docker / packageName := RuntimeImages.name(executableScriptName.value, "archive")
Universal / sourceDirectory ~= { original =>
  sys.env.get("RUNTIME_PACKAGE_DIR").map(path => file(path)).getOrElse(original)
}
Docker / version     := version.value
dockerBaseImage      := "eclipse-temurin:21-jre"
dockerUpdateLatest   := false

libraryDependencies += "org.slf4j" % "slf4j-simple" % "2.0.17"

lazy val lambdaZip = taskKey[File]("Package the archive Lambda")
lambdaZip := Def.uncached {
  val output = baseDirectory.value / "target" / "archive-lambda.zip"
  IO.createDirectory(output.getParentFile)
  val convert = fileConverter.value
  val refs = (Runtime / dependencyClasspath).value.map(_.data) :+ (Compile / packageBin).value
  val jars = refs.map(r => convert.toPath(r).toFile).distinctBy(_.getName)
  // The archive path uses the database and Cats Effect, never Kafka or HTTP clients.
  val runtime = Seq("archive-service_", "common_", "scala-", "scala3-", "cats-", "scalikejdbc",
    "HikariCP-", "config-", "postgresql-", "slf4j-", "commons-", "checker-", "reactive-streams-",
    "smithydef_", "smithy4s-", "jsoniter-", "alloy-")
  IO.zip(jars.filter(f => runtime.exists(f.getName.startsWith)).map(f => f -> ("lib/" + f.getName)), output, None)
  output
}

// Compose runs the polling worker. AWS builds add a Java Lambda runtime stage.
import com.typesafe.sbt.packager.docker.{Cmd, ExecCmd}
dockerCommands ++= {
  if (sys.env.get("ARCHIVE_LAMBDA_IMAGE").contains("true"))
    Seq(
      Cmd("FROM", "public.ecr.aws/lambda/java:21"),
      Cmd("COPY", "--from=mainstage /opt/docker/lib/ /var/task/lib/"),
      Cmd("COPY", "--from=mainstage /opt/docker/conf/postgres-ca.pem /opt/docker/conf/postgres-ca.pem"),
      // Lambda assigns its own unprivileged UID outside the native-packager group.
      Cmd("RUN", "chmod 755 /var/task/lib /opt/docker /opt/docker/conf && chmod 644 /var/task/lib/*.jar /opt/docker/conf/postgres-ca.pem"),
      ExecCmd("CMD", "retryagain.archive.ArchiveLambda::handle")
    )
  else Seq.empty
}
