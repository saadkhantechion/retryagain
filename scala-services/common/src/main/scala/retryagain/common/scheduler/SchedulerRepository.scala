package retryagain.common.scheduler

import cats.effect.IO
import retryagain.smithy.api.scheduler.*

import java.util.UUID

trait SchedulerRepository:
  def create(name: String): IO[SchedulerResult]
  def find(id: UUID): IO[Option[SchedulerResult]]
  def list(): IO[List[SchedulerResult]]
  def update(id: UUID, name: String): IO[Option[SchedulerResult]]
  def delete(id: UUID): IO[Boolean]
  def setPolicies(id: UUID, policies: List[PolicyReference]): IO[SchedulerResult]
  def setRunning(id: UUID, running: Boolean): IO[Boolean]
