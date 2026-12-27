package retryagain.common

import cats.effect.IO
import retryagain.domain.TenantContext
import scalikejdbc.DBSession

trait TenantDatabase:
  def localTx[A](tenant: TenantContext)(operation: DBSession => A): IO[A]
  def readOnly[A](tenant: TenantContext)(operation: DBSession => A): IO[A]
  def snapshot[A](tenant: TenantContext)(operation: DBSession => A): IO[A]

  // HTTP repositories resolve the verified context inside IO on each invocation.
  final def forRequest(request: RequestTenant): RequestDatabase = new RequestDatabase(this, request)

final class RequestDatabase private[common] (db: TenantDatabase, request: RequestTenant):
  def localTx[A](operation: DBSession => A): IO[A]  = request.current.flatMap(db.localTx(_)(operation))
  def readOnly[A](operation: DBSession => A): IO[A] = request.current.flatMap(db.readOnly(_)(operation))
  def snapshot[A](operation: DBSession => A): IO[A] = request.current.flatMap(db.snapshot(_)(operation))

final case class TenantUnavailable(tenant: TenantContext) extends RuntimeException("Tenant unavailable")
