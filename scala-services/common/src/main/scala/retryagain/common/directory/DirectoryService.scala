package retryagain.common.directory

import retryagain.common.access.AccessGrant

import cats.effect.IO
import retryagain.smithy.api.directory.*
trait DirectoryService:
  def callbacks(id: java.util.UUID): IO[History]
  def policies(service: String, group: String): IO[History]
  def users: IO[Directory]
  def put(member: Member, actor: String): IO[Member]
  def permissions(grant: AccessGrant): IO[Set[String]]
