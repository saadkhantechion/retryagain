package retryagain.common

import cats.effect.IO
import java.sql.SQLException
import retryagain.api.StorageFailure

private object Storage:
  def apply[A](op: IO[A], foreignKeyError: => Throwable = StorageFailure()): IO[A] =
    op.adaptError {
      case ex: SQLException if ex.getSQLState == "23503" => foreignKeyError
      case _ => StorageFailure()
    }
