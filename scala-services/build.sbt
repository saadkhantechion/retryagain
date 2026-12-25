ThisBuild / scalaVersion := "3.3.5"

lazy val root = project.in(file(".")).aggregate(receiver).settings(publish / skip := true)

lazy val receiver = project.in(file("receiver")).settings(
  libraryDependencies ++= Seq(
    "dev.zio" %% "zio" % "2.1.14",
    "dev.zio" %% "zio-json" % "0.7.3",
    "org.postgresql" % "postgresql" % "42.7.5",
    "com.zaxxer" % "HikariCP" % "5.1.0",
    "org.flywaydb" % "flyway-core" % "10.20.1",
    "org.flywaydb" % "flyway-database-postgresql" % "10.20.1",
    ("io.cucumber" %% "cucumber-scala" % "8.20.0" % Test).cross(CrossVersion.for3Use2_13)
  ),
  Test / run / fork := true,
  Compile / run / fork := true
)
