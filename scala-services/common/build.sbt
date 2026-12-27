libraryDependencies ++= Seq(
  "com.typesafe"     % "config"      % "1.4.3",
  "com.zaxxer"       % "HikariCP"    % "5.1.0",
  "org.typelevel"   %% "cats-effect" % "3.7.1",
  "org.postgresql"   % "postgresql"  % "42.7.5",
  "org.scalikejdbc" %% "scalikejdbc" % "4.3.5"
)

libraryDependencies ++= Seq(
  "com.nimbusds" % "nimbus-jose-jwt" % "10.5",
  "org.http4s"  %% "http4s-core"     % "0.23.39"
)
