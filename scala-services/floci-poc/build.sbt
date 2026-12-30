publish / skip := true
libraryDependencies ++= Seq(
  "com.typesafe"    % "config"     % "1.4.3",
  "org.postgresql"  % "postgresql" % "42.7.5",
  "org.scalikejdbc" %% "scalikejdbc" % "4.3.5"
)

lazy val lambdaZip = taskKey[File]("Package the local scheduler probe")
lambdaZip := Def.uncached {
  val output = baseDirectory.value / "target" / "probe.zip"
  IO.createDirectory(output.getParentFile)
  val convert = fileConverter.value
  val refs = (Runtime / dependencyClasspath).value.map(_.data) :+ (Compile / packageBin).value
  val jars = refs.map(r => convert.toPath(r).toFile).distinctBy(_.getName)
  IO.zip(jars.map(f => f -> ("lib/" + f.getName)), output, None)
  output
}
