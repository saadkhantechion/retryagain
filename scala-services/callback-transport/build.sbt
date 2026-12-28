name := "callback-transport"

libraryDependencies ++= Seq(
  "software.amazon.awssdk" % "kinesis"      % "2.31.78",
  "software.amazon.awssdk" % "sqs"          % "2.31.78",
  "software.amazon.awssdk" % "sns"          % "2.31.78",
  "software.amazon.awssdk" % "sts"          % "2.31.78"
)
