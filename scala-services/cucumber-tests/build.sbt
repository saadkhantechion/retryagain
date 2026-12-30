publish / skip           := true
Test / fork              := true
Test / parallelExecution := false

libraryDependencies ++= Seq(
  "io.cucumber" %% "cucumber-scala" % "9.3.0" % Test,
  "io.cucumber"  % "cucumber-junit" % "8.1.0" % Test,
  // Cucumber 8 requires a JSON provider for the HTML report.
  "tools.jackson.core"  % "jackson-databind" % "3.3.1"  % Test,
  "com.jayway.jsonpath" % "json-path"        % "2.9.0"  % Test,
  "junit"               % "junit"            % "4.13.2" % Test,
  "com.github.sbt"      % "junit-interface"  % "0.13.3" % Test,
  "org.postgresql"      % "postgresql"       % "42.7.5" % Test,
  "org.scalikejdbc"    %% "scalikejdbc"      % "4.3.5"  % Test
)

// Forked tests must never sign local emulator requests with developer credentials.
Test / envVars ++= Map("AWS_ACCESS_KEY_ID" -> "test", "AWS_SECRET_ACCESS_KEY" -> "test")
