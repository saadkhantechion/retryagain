name := "messaging"

libraryDependencies += "org.typelevel"   %% "cats-effect"   % "3.7.1"
libraryDependencies += "org.apache.kafka" % "kafka-clients" % "4.2.0"
libraryDependencies += "com.typesafe" % "config" % "1.4.3"
libraryDependencies += "junit" % "junit" % "4.13.2" % Test
libraryDependencies += "com.github.sbt" % "junit-interface" % "0.13.3" % Test
