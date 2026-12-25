package retryagain.management

import cats.effect.IO
import retryagain.domain.Scope

trait PolicyManagement:
  def pause(scope: Scope): IO[Unit]
  def resume(scope: Scope): IO[Unit]
