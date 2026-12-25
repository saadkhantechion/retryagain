publish / skip := true
Test / fork    := true

libraryDependencies ++= Seq(
  ("io.cucumber"    %% "cucumber-scala"  % "8.20.0" % Test).cross(CrossVersion.for3Use2_13),
  "io.cucumber"      % "cucumber-junit"  % "7.15.0" % Test,
  "junit"            % "junit"           % "4.13.2" % Test,
  "com.github.sbt"   % "junit-interface" % "0.13.3" % Test,
  "org.postgresql"   % "postgresql"      % "42.7.5" % Test,
  "org.scalikejdbc" %% "scalikejdbc"     % "4.3.5"  % Test
)
