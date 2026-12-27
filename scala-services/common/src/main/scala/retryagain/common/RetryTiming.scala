package retryagain.common

import retryagain.smithy.api.policy.RetryInterval

import java.time.Instant

object RetryTiming:
  /** Zero completed attempts means the delay before the first delivery. */
  def delaySeconds(interval: RetryInterval, completed: Int): Int =
    require(completed >= 0)
    interval match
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

  def nextDue(interval: RetryInterval, completed: Int, completedAt: Instant): Instant =
    completedAt.plusSeconds(delaySeconds(interval, completed).toLong)
