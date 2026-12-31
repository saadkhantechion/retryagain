package retryagain.management

import cats.effect.IO
import cats.effect.Resource
import org.http4s.HttpRoutes
import retryagain.common.alert.{AlertRepository, AlertService}
import retryagain.common.apiclient.{ApiClientRepository, ApiClientService}
import retryagain.management.archive.{ArchiveRepository, ArchiveService}
import retryagain.common.callback.{CallbackConnections, CallbackRepository, CallbackService}
import retryagain.common.directory.{DirectoryRepository, DirectoryService}
import retryagain.common.policy.{PolicyRepository, PolicyService}
import retryagain.common.recovery.{RecoveryRepository, RecoveryService}
import retryagain.common.scheduler.{SchedulerRepository, SchedulerService}
import retryagain.smithy.api.callback.CallbackApi
import retryagain.smithy.api.policy.PolicyApi
import retryagain.smithy.api.scheduler.SchedulerApi
import retryagain.smithy.api.scheduler.SchedulerControlApi

trait ManagementRegistry:
  lazy val alertRepository: AlertRepository
  lazy val alertService: AlertService
  lazy val directoryService: DirectoryService
  lazy val directoryRepository: DirectoryRepository
  lazy val purgeRepository: retryagain.common.purge.PurgeRepository
  lazy val purgeService: retryagain.common.purge.PurgeService
  lazy val archiveRepository: ArchiveRepository
  lazy val archiveService: ArchiveService
  lazy val callbackRepository: CallbackRepository
  lazy val policyRepository: PolicyRepository
  lazy val connections: CallbackConnections
  lazy val callbackService: CallbackService
  lazy val policyService: PolicyService
  lazy val callbackApi: CallbackApi[IO]
  lazy val policyApi: PolicyApi[IO]
  lazy val schedulerRepository: SchedulerRepository
  lazy val schedulerService: SchedulerService
  lazy val schedulerApi: SchedulerApi[IO]
  lazy val schedulerControlApi: SchedulerControlApi[IO]
  lazy val recoveryRepository: RecoveryRepository
  lazy val recoveryService: RecoveryService
  lazy val apiClientRepository: ApiClientRepository
  lazy val apiClientService: ApiClientService
  lazy val routes: Resource[IO, HttpRoutes[IO]]
