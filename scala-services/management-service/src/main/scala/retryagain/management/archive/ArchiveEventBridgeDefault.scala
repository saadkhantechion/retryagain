package retryagain.management.archive

import cats.effect.{IO, Resource}
import com.typesafe.config.Config
import java.net.URI
import java.util.UUID
import retryagain.smithy.api.archive.{ArchiveInvocation, ArchiveSchedule}
import smithy4s.Blob
import smithy4s.json.Json
import software.amazon.awssdk.core.SdkBytes
import software.amazon.awssdk.regions.Region
import software.amazon.awssdk.services.lambda.LambdaClient
import software.amazon.awssdk.services.lambda.model.{InvocationType, InvokeRequest}
import software.amazon.awssdk.services.scheduler.SchedulerClient
import software.amazon.awssdk.services.scheduler.model.*

trait ArchiveEventBridgeDefault extends ArchiveEventBridge:
  lazy val settings: Config
  private lazy val region = Region.of(settings.getString("region"))
  private lazy val name = settings.getString("schedule")
  private lazy val group = settings.getString("group")
  private lazy val function = settings.getString("function")
  private lazy val endpoint = Option.when(settings.hasPath("endpoint")) {
    val uri = URI.create(settings.getString("endpoint"))
    require(uri.getHost == "127.0.0.1")
    uri
  }

  private def scheduler[A](op: SchedulerClient => A): IO[A] =
    Resource.fromAutoCloseable(IO.blocking {
      val builder = SchedulerClient.builder().region(region)
      endpoint.foreach(builder.endpointOverride)
      builder.build()
    }).use(client => IO.blocking(op(client)))

  private def current(client: SchedulerClient): Option[GetScheduleResponse] =
    try
      val result = client.getSchedule(GetScheduleRequest.builder().name(name).groupName(group).build())
      require(result.target().arn() == function, "Unexpected archive schedule target")
      Some(result)
    catch case _: ResourceNotFoundException => None

  private def read(s: GetScheduleResponse): ArchiveSchedule =
    val days = Json.read[ArchiveInvocation](Blob(s.target().input())).fold(throw _, identity).ageDays.get
    val rate = raw"rate\((\d+) hours?\)".r
    val hours = s.scheduleExpression() match
      case rate(value) => value.toInt
      case _ => throw new IllegalArgumentException("Unsupported archive schedule")
    ArchiveSchedule(days, hours, s.state() == ScheduleState.DISABLED)

  private def update(s: GetScheduleResponse): UpdateScheduleRequest.Builder =
    UpdateScheduleRequest.builder().name(name).groupName(group)
      .scheduleExpression(s.scheduleExpression()).scheduleExpressionTimezone(s.scheduleExpressionTimezone())
      .startDate(s.startDate()).endDate(s.endDate()).description(s.description()).kmsKeyArn(s.kmsKeyArn())
      .actionAfterCompletion(s.actionAfterCompletionAsString()).flexibleTimeWindow(s.flexibleTimeWindow())
      .state(s.state()).target(s.target())

  override def get: IO[Option[ArchiveSchedule]] = scheduler(client => current(client).map(read))

  override def put(days: Int, hours: Int): IO[ArchiveSchedule] = scheduler { client =>
    val rate = if hours == 1 then "rate(1 hour)" else s"rate($hours hours)"
    val event = ArchiveInvocation("aws.scheduler", Some("<aws.scheduler.scheduled-time>"), Some(days))
    val payload = Json.writeBlob(event).toUTF8String
    current(client) match
      case None =>
        val target = Target.builder().arn(function).roleArn(settings.getString("role")).input(payload).build()
        client.createSchedule(CreateScheduleRequest.builder().name(name).groupName(group)
          .scheduleExpression(rate).state(ScheduleState.ENABLED).target(target)
          .flexibleTimeWindow(FlexibleTimeWindow.builder().mode(FlexibleTimeWindowMode.OFF).build()).build())
      case Some(s) =>
        client.updateSchedule(update(s).scheduleExpression(rate).target(s.target().toBuilder.input(payload).build()).build())
    read(current(client).get)
  }

  override def pause(paused: Boolean): IO[Option[ArchiveSchedule]] = scheduler { client =>
    current(client).map { s =>
      val previous = read(s)
      if previous.paused != paused then
        val state = if paused then ScheduleState.DISABLED else ScheduleState.ENABLED
        client.updateSchedule(update(s).state(state).build())
      previous.copy(paused = paused)
    }
  }

  override def delete: IO[Unit] = scheduler { client =>
    current(client).foreach(_ => client.deleteSchedule(DeleteScheduleRequest.builder().name(name).groupName(group).build()))
  }

  override def invoke(id: UUID): IO[Unit] =
    Resource.fromAutoCloseable(IO.blocking {
      val builder = LambdaClient.builder().region(region)
      endpoint.foreach(builder.endpointOverride)
      builder.build()
    }).use { client =>
      IO.blocking {
        val payload = Json.writeBlob(ArchiveInvocation("management", runId = Some(id))).toUTF8String
        val result = client.invoke(InvokeRequest.builder().functionName(function).invocationType(InvocationType.EVENT)
          .payload(SdkBytes.fromUtf8String(payload)).build())
        require(result.statusCode() == 202, "Archive invocation rejected")
      }
    }

  override def configurePurge(days: Int, enabled: Boolean): IO[Unit] = scheduler { client =>
    val purgeName = settings.getString("schedule") + "-purge"
    val state = if enabled then ScheduleState.ENABLED else ScheduleState.DISABLED
    val event = ArchiveInvocation("purge.scheduler", Some("<aws.scheduler.scheduled-time>"), Some(days))
    val payload = Json.writeBlob(event).toUTF8String
    val previous =
      try Some(client.getSchedule(GetScheduleRequest.builder().name(purgeName).groupName(group).build()))
      catch case _: ResourceNotFoundException => None
    val start = java.time.Instant.now().plusSeconds(7 * 86400)
    previous match
      case Some(s) =>
        require(s.target().arn() == function && s.target().roleArn() == settings.getString("role"))
        val request = update(s).name(purgeName).state(state).scheduleExpression("rate(7 days)")
          .target(s.target().toBuilder.input(payload).build())
        if enabled && s.state() == ScheduleState.DISABLED then request.startDate(start)
        client.updateSchedule(request.build())
      case None if enabled =>
        val target = Target.builder().arn(function).roleArn(settings.getString("role")).input(payload).build()
        client.createSchedule(CreateScheduleRequest.builder().name(purgeName).groupName(group)
          .scheduleExpression("rate(7 days)").state(state).startDate(start).target(target)
          .flexibleTimeWindow(FlexibleTimeWindow.builder().mode(FlexibleTimeWindowMode.OFF).build()).build())
      case None => ()
    ()
  }
