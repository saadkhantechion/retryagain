package retryagain.domain

import java.time.Instant
import java.util.UUID

final case class Scope(service: String, group: String)
final case class TransactionKey(scope: Scope, id: UUID)

enum Submission:
  case Failure(key: TransactionKey, occurredAt: Instant, originalJson: String)
  case Success(key: TransactionKey, occurredAt: Instant)

enum Receipt:
  case Registered
  case Manual
  case Existing(state: String)
  case Resolved

enum Rejection:
  case UnknownTransaction, UnknownPolicy, Conflict
