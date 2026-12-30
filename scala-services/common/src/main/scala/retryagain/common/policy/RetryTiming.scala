package retryagain.common.policy

import retryagain.smithy.api.policy.RetryInterval

import java.time.Instant

object RetryTiming:
  /** Zero completed attempts means the delay before the first delivery. */
  def delaySeconds(interval: RetryInterval, completed: Int): Int =
    require(completed >= 0)
    interval match
      case RetryInterval.ManualCase(_) => throw new IllegalArgumentException("Manual retries have no automatic delay")
      case RetryInterval.SequenceCase(v) =>
        require(v.delaysSeconds.nonEmpty && v.delaysSeconds.forall(_ > 0))
        v.delaysSeconds.lift(completed).getOrElse(throw new IllegalArgumentException("Sequence exhausted"))
      case RetryInterval.FixedCase(v) =>
        require(v.intervalSeconds > 0)
        v.intervalSeconds
      case RetryInterval.BackoffCase(v) =>
        require(v.initialDelaySeconds > 0 && v.multiplier > 1 && v.maxDelaySeconds >= v.initialDelaySeconds)
        var delay     = v.initialDelaySeconds
        var remaining = completed
        while remaining > 0 && delay < v.maxDelaySeconds do
          delay = math.min(v.maxDelaySeconds.toLong, delay.toLong * v.multiplier).toInt
          remaining -= 1
        delay

  def automaticDelay(interval: RetryInterval, completed: Int): Option[Int] = interval match
    case RetryInterval.ManualCase(_)                                        => None
    case RetryInterval.SequenceCase(v) if completed >= v.delaysSeconds.size => None
    case _                                                                  => Some(delaySeconds(interval, completed))

  def nextDue(interval: RetryInterval, completed: Int, completedAt: Instant): Instant =
    completedAt.plusSeconds(delaySeconds(interval, completed).toLong)
