package retryagain.management

import cats.effect.IO
import retryagain.smithy.api.directory.*
import retryagain.common.directory.DirectoryService
trait DirectoryApiDefault extends DirectoryApi[IO]:
  lazy val service: DirectoryService
  lazy val permissions: cats.effect.IOLocal[Set[String]]
  def currentPermissions(): IO[Access] = permissions.get.map(p => Access(p.toList.sorted))
  lazy val actor: cats.effect.IOLocal[Option[String]]
  def callbackHistory(id: java.util.UUID): IO[History]                   = service.callbacks(id)
  def policyHistory(serviceName: String, groupName: String): IO[History] = service.policies(serviceName, groupName)
  def listUsers(): IO[Directory]                                         = service.users
  def putUser(subject: String, role: String, enabled: Boolean): IO[Member] =
    actor.get.flatMap(
      _.fold[IO[Member]](IO.raiseError(InvalidMember()))(service.put(Member(subject, role, enabled), _))
    )
