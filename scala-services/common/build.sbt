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

libraryDependencies ++= Seq(
  "com.disneystreaming.smithy4s" %% "smithy4s-json" % smithy4sVersion.value,
  "org.apache.kafka"              % "kafka-clients" % "4.2.0",
  "software.amazon.awssdk"        % "kinesis"       % "2.31.78",
  "software.amazon.awssdk"        % "sqs"           % "2.31.78",
  "software.amazon.awssdk"        % "sns"           % "2.31.78",
  "software.amazon.awssdk"        % "sts"           % "2.31.78",
  "junit"                         % "junit"         % "4.13.2" % Test,
  "com.github.sbt"                % "junit-interface" % "0.13.3" % Test
)
