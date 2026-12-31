package retryagain.archive

import cats.effect.unsafe.implicits.global
import com.typesafe.config.ConfigFactory
import java.io.{InputStream, OutputStream}
import java.nio.charset.StandardCharsets.UTF_8
import java.time.Instant
import java.util.UUID
import retryagain.common.database.DatabasePool
import retryagain.smithy.api.archive.ArchiveInvocation
import smithy4s.Blob
import smithy4s.json.Json

final class ArchiveLambda:
  def handle(input: InputStream, output: OutputStream): Unit =
    val event = Json.read[ArchiveInvocation](Blob(input.readAllBytes())).fold(throw _, identity)
    val config = ConfigFactory.load().getConfig("retryagain.archive")
    val limit = config.getInt("batch-size")
    val batches = config.getInt("lambda.max-batches")
    DatabasePool.resource(config.getConfig("database")).use { pool =>
      val registry = new ArchiveRegistryDefault:
        override lazy val dataSource = pool
      val jobs = registry.archiveBatchRepository
      event match
        case ArchiveInvocation("aws.scheduler", Some(at), age, None) =>
          val id = UUID.nameUUIDFromBytes(s"archive:${Instant.parse(at)}".getBytes(UTF_8))
          jobs.scheduled(id, age.getOrElse(config.getInt("lambda.age-days")), limit, batches)
        case ArchiveInvocation("purge.scheduler", Some(at), Some(days), None) =>
          val id = UUID.nameUUIDFromBytes(s"purge:${Instant.parse(at)}".getBytes(UTF_8))
          jobs.purge(id, days, limit, batches)
        case ArchiveInvocation("management", None, None, Some(id)) =>
          jobs.manual(id, limit, batches)
        case _ => cats.effect.IO.raiseError(new IllegalArgumentException("Invalid archive invocation"))
    }.unsafeRunSync()
    output.write("{}".getBytes(UTF_8))
