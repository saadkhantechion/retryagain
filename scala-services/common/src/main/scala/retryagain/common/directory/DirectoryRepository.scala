package retryagain.common.directory

import cats.effect.IO
import retryagain.smithy.api.directory.*
trait DirectoryRepository:
  def callbacks(id: java.util.UUID): IO[History]
  def policies(service: String, group: String): IO[History]
  def users: IO[Directory]
  def put(member: Member, actor: String): IO[Member]
  def find(subject: String): IO[Option[Member]]
