package retryagain.common.database

import cats.effect.IO
import retryagain.smithy.api.receiver.StorageFailure

import java.sql.SQLException

private[retryagain] object Storage:
  def apply[A](op: IO[A], foreignKeyError: => Throwable = StorageFailure()): IO[A] =
    op.adaptError {
      case ex: SQLException if ex.getSQLState == "23503" => foreignKeyError
      case _                                             => StorageFailure()
    }
