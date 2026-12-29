package retryagain.common.directory

import retryagain.common.access.AccessGrant

import cats.effect.IO
import retryagain.smithy.api.directory.*
trait DirectoryServiceDefault extends DirectoryService:
  lazy val repository: DirectoryRepository
  def callbacks(id: java.util.UUID): IO[History]            = repository.callbacks(id)
  def policies(service: String, group: String): IO[History] = repository.policies(service, group)
  def users: IO[Directory]                                  = repository.users
  def put(member: Member, actor: String): IO[Member] =
    if member.subject == actor || member.subject.isBlank || member.subject.trim != member.subject ||
      member.subject.length > 256 || member.subject.exists(_.isControl) ||
      !Set("admin", "operator", "viewer").contains(member.role)
    then IO.raiseError(InvalidMember())
    else repository.put(member, actor)
  def permissions(grant: AccessGrant): IO[Set[String]] =
    val operator = Set("read", "write")
    val admin    = operator ++ Set("clients", "users")
    if grant.scopes.contains("retryagain.user") then
      repository.find(grant.subject).map {
        case None if grant.scopes.contains("retryagain.bootstrap") => admin
        case Some(Member(_, "admin", true))                        => admin
        case Some(Member(_, "operator", true))                     => operator
        case Some(Member(_, "viewer", true))                       => Set("read")
        case _                                                     => Set.empty[String]
      }
    else IO.pure(operator ++ Set("clients", "users").filter(p => grant.scopes.contains("retryagain." + p)))
