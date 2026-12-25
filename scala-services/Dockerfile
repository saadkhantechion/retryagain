FROM eclipse-temurin:21-jdk
WORKDIR /app
ADD https://repo.maven.apache.org/maven2/org/scala-sbt/sbt-launch/1.10.7/sbt-launch-1.10.7.jar /sbt.jar
COPY build.sbt .
COPY project/build.properties project/
COPY receiver/src receiver/src
RUN java -jar /sbt.jar receiver/compile receiver/Test/compile
ENTRYPOINT ["java","-jar","/sbt.jar"]
CMD ["receiver/runMain Receiver"]