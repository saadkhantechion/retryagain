package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import com.typesafe.config.ConfigFactory
import retryagain.common.database.DatabasePool
import scala.concurrent.duration.*
import javax.sql.DataSource

private object LoadProbe:
  private val config = ConfigFactory.load().getConfig("retryagain.ftests")
  private def setting(key: String, max: Int): Int =
    val value = config.getInt("load." + key)
    require(value >= 1 && value <= max, s"$key must be 1..$max")
    value
  val rows                    = setting("rows", 50000)
  val workers                 = setting("concurrency", 32)
  val schedulerBatch          = setting("scheduler-batch", 1000)
  val bulkBatch               = setting("bulk-batch", 1000)
  def batches(size: Int): Int = (rows + size - 1) / size
  def id(index: Int): String  = f"459d4063-fbae-41d5-96cf-$index%012d"
  def pooled[A](run: DataSource => IO[A]): A =
    DatabasePool.resource(config.getConfig("database")).use(ds => run(ds)).timeout(10.minutes).unsafeRunSync()

  def measure[A](label: String, count: Int, parallel: Int)(run: Int => IO[(Int, A)]): IO[List[A]] =
    IO.parSequenceN(parallel)(List.tabulate(count)(i => IO.defer(run(i)).timed)).timed.map { case (elapsed, results) =>
      val samples               = results.map(_._1.toNanos / 1e6).sorted
      val units                 = results.map(_._2._1).sum
      def percentile(p: Double) = samples(math.ceil(samples.size * p).toInt - 1)
      val rate                  = units * 1e9 / elapsed.toNanos
      val batch = if label == "bulk" then bulkBatch else if label == "scheduler" then schedulerBatch else 1
      println(
        f"LOAD $label batch=$batch units=$units calls=$count parallel=$parallel elapsed_ms=${elapsed.toMillis} rate_per_s=$rate%.1f p50_ms=${percentile(0.5)}%.2f p95_ms=${percentile(0.95)}%.2f"
      )
      results.map(_._2._2)
    }
