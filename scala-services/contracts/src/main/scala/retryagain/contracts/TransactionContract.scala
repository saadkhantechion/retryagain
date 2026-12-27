package retryagain.contracts

import retryagain.domain.*
import retryagain.smithy.api.receiver.*
import smithy4s.Document

/** Keep the original JSON for JSONB equality, including any sender extensions. */
final case class OriginalJson(value: String, authorizedService: String):
  override def toString: String = "OriginalJson([redacted])"

object TransactionContract:
  def submission(e: TransactionEnvelope, body: OriginalJson): Either[InvalidMessage, Submission] =
    val scope = Scope(e.transactionServiceName.value, e.transactionGroupName.value)
    val key   = TransactionKey(scope, e.transactionUUID)
    val time  = e.transactionTimestamp.toInstant
    e.transactionStatus match
      case TransactionStatus.SUCCESS => Right(Submission.Success(key, time))
      case TransactionStatus.FAILED =>
        Either.cond(
          e.transactionPayload.exists(_ != Document.DNull),
          Submission.Failure(key, time, body.value),
          InvalidMessage()
        )
