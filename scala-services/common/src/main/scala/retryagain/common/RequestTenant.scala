package retryagain.common

import cats.effect.{IO, IOLocal}
import retryagain.domain.TenantContext

/** Scoped to the authenticated request fiber. There is deliberately no default. */
final class RequestTenant private (local: IOLocal[Option[TenantContext]]):
  def current: IO[TenantContext] =
    local.get.flatMap(IO.fromOption(_)(new IllegalStateException("No authenticated tenant")))
  def use[A](value: TenantContext)(op: IO[A]): IO[A] =
    local.get.bracket(previous => local.set(Some(value)) *> op)(local.set)

object RequestTenant:
  def create: IO[RequestTenant] = IOLocal(Option.empty[TenantContext]).map(new RequestTenant(_))
