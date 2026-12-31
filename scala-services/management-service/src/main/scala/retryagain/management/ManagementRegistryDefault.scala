package retryagain.management

import cats.effect.IO
import cats.effect.Resource
import cats.syntax.semigroupk.*
import org.http4s.HttpRoutes
import retryagain.common.access.AccessControl
import retryagain.common.alert.{AlertRepository, AlertRepositoryDefault, AlertService, AlertServiceDefault}
import retryagain.common.apiclient.{
  ApiClientRepository,
  ApiClientRepositoryDefault,
  ApiClientService,
  ApiClientServiceDefault
}
import retryagain.management.archive.{ArchiveRepository, ArchiveRepositoryDefault, ArchiveService, ArchiveServiceDefault}
import retryagain.common.callback.{
  CallbackConnections,
  CallbackRepository,
  CallbackRepositoryDefault,
  CallbackService,
  CallbackServiceDefault
}
import retryagain.common.directory.{
  DirectoryRepository,
  DirectoryRepositoryDefault,
  DirectoryService,
  DirectoryServiceDefault
}
import retryagain.common.policy.{PolicyRepository, PolicyRepositoryDefault, PolicyService, PolicyServiceDefault}
import retryagain.common.recovery.{
  RecoveryRepository,
  RecoveryRepositoryDefault,
  RecoveryService,
  RecoveryServiceDefault
}
import retryagain.common.scheduler.{
  SchedulerRepository,
  SchedulerRepositoryDefault,
  SchedulerService,
  SchedulerServiceDefault
}
import retryagain.smithy.api.callback.CallbackApi
import retryagain.smithy.api.policy.PolicyApi
import retryagain.smithy.api.scheduler.SchedulerApi
import retryagain.smithy.api.scheduler.SchedulerControlApi
import smithy4s.http4s.SimpleRestJsonBuilder

trait ManagementRegistryDefault extends ManagementRegistry with retryagain.common.database.DatabaseBindings:
  self =>
  lazy val access: AccessControl = AccessControl.console

  override lazy val alertRepository: AlertRepository = new AlertRepositoryDefault:
    override lazy val database = self.database
  override lazy val alertService: AlertService = new AlertServiceDefault:
    override lazy val repository = self.alertRepository

  override lazy val directoryRepository: DirectoryRepository = new DirectoryRepositoryDefault:
    override lazy val database = self.database
  override lazy val directoryService: DirectoryService = new DirectoryServiceDefault:
    override lazy val repository = self.directoryRepository
  override lazy val archiveRepository: ArchiveRepository = new ArchiveRepositoryDefault:
    override lazy val database = self.database
  lazy val archiveSettings: com.typesafe.config.Config =
    com.typesafe.config.ConfigFactory.load().getConfig("retryagain.management.archive")

  private lazy val eventBridge = Option.when(archiveSettings.getBoolean("eventbridge")) {
    new retryagain.management.archive.ArchiveEventBridgeDefault:
      override lazy val settings = self.archiveSettings
  }

  override lazy val archiveService: ArchiveService = new ArchiveServiceDefault:
    override lazy val repository = self.archiveRepository
    override lazy val remote = self.eventBridge

  override lazy val purgeRepository = new retryagain.common.purge.PurgeRepositoryDefault:
    override lazy val database = self.database
    override lazy val eventBridge = self.eventBridge.isDefined

  override lazy val purgeService = new retryagain.common.purge.PurgeServiceDefault:
    override lazy val repository = self.purgeRepository
    def schedule(days: Int, enabled: Boolean): IO[Unit] =
      self.eventBridge.fold(IO.unit)(_.configurePurge(days, enabled))
    def dispatch(id: java.util.UUID): IO[Unit] = self.eventBridge.fold(IO.unit)(_.invoke(id))

  override lazy val callbackRepository: CallbackRepository = new CallbackRepositoryDefault:
    override lazy val database = self.database

  override lazy val policyRepository: PolicyRepository = new PolicyRepositoryDefault:
    override lazy val database = self.database

  override lazy val connections: CallbackConnections = new retryagain.transport.CallbackConnectionsDefault:
    override lazy val destinations =
      com.typesafe.config.ConfigFactory.load().getConfig("retryagain.executor.destinations")

  override lazy val callbackService: CallbackService = new CallbackServiceDefault:
    override lazy val repository  = self.callbackRepository
    override lazy val connections = self.connections

  override lazy val policyService: PolicyService = new PolicyServiceDefault:
    override lazy val repository = self.policyRepository
    override lazy val callbacks  = self.callbackService

  override lazy val callbackApi: CallbackApi[IO] = new CallbackApiDefault:
    override lazy val service = self.callbackService

  override lazy val policyApi: PolicyApi[IO] = new PolicyApiDefault:
    override lazy val service = self.policyService

  override lazy val schedulerRepository: SchedulerRepository = new SchedulerRepositoryDefault:
    override lazy val database = self.database

  override lazy val schedulerService: SchedulerService = new SchedulerServiceDefault:
    override lazy val repository = self.schedulerRepository

  override lazy val schedulerApi: SchedulerApi[IO] = new SchedulerApiDefault:
    override lazy val service = self.schedulerService

  override lazy val schedulerControlApi: SchedulerControlApi[IO] = new SchedulerControlApiDefault:
    override lazy val service = self.schedulerService

  override lazy val recoveryRepository: RecoveryRepository = new RecoveryRepositoryDefault:
    override lazy val database = self.database
  override lazy val recoveryService: RecoveryService = new RecoveryServiceDefault:
    override lazy val repository = self.recoveryRepository

  override lazy val apiClientRepository: ApiClientRepository = new ApiClientRepositoryDefault {}
  override lazy val apiClientService: ApiClientService = new ApiClientServiceDefault:
    override lazy val repository = self.apiClientRepository

  override lazy val routes: Resource[IO, HttpRoutes[IO]] =
    for
      actor  <- Resource.eval(cats.effect.IOLocal(Option.empty[String]))
      rights <- Resource.eval(cats.effect.IOLocal(Set.empty[String]))
      currentActor = actor
      alertApi = new AlertApiDefault:
        override lazy val service = self.alertService
      alerts <- SimpleRestJsonBuilder.routes(alertApi).resource
      directoryApi = new DirectoryApiDefault:
        override lazy val service     = self.directoryService
        override lazy val actor       = currentActor
        override lazy val permissions = rights
      directory <- SimpleRestJsonBuilder.routes(directoryApi).resource
      archiveApi = new ArchiveApiDefault:
        override lazy val service = self.archiveService
        override lazy val subject = actor
      archives <- SimpleRestJsonBuilder.routes(archiveApi).resource
      purgeApi = new PurgeApiDefault:
        override lazy val service = self.purgeService
        override lazy val subject = currentActor
      purge <- SimpleRestJsonBuilder.routes(purgeApi).resource
      clientsApi = new ApiClientsDefault:
        override lazy val service = self.apiClientService
        override lazy val subject = actor
      clients <- SimpleRestJsonBuilder.routes(clientsApi).resource
      recoveryApi = new RecoveryApiDefault:
        override lazy val permissions = rights
        override lazy val service     = self.recoveryService
        override lazy val subject     = actor
      recovery   <- SimpleRestJsonBuilder.routes(recoveryApi).resource
      callbacks  <- SimpleRestJsonBuilder.routes(callbackApi).resource
      policies   <- SimpleRestJsonBuilder.routes(policyApi).resource
      schedulers <- SimpleRestJsonBuilder.routes(schedulerApi).resource
      control    <- SimpleRestJsonBuilder.routes(schedulerControlApi).resource
    yield
      val admin         = ManagementVersion(clients).orNotFound
      val authenticated = access
      val api = ManagementVersion(
        directory <+> callbacks <+> policies <+> schedulers <+> control <+> recovery <+> archives <+> purge <+> alerts
      ).orNotFound
      authenticated.login("/management/login") <+> HttpRoutes.of[IO] { case request =>
        authenticated.authorize(request, "retryagain.manage") { grant =>
          val run = IO.defer {
            directoryService.permissions(grant).flatMap { allowed =>
              val resource = request.uri.path.segments.map(_.decoded()).filter(_.nonEmpty).take(2)
              val permission = resource match
                case Vector("management", "users")                => "users"
                case Vector("management", "api-clients")          => "clients"
                case _ if request.method == org.http4s.Method.GET => "read"
                case _                                            => "write"
              if !allowed.contains(permission) then IO.pure(org.http4s.Response[IO](org.http4s.Status.Forbidden))
              else if permission == "clients" then admin(request)
              else rights.get.bracket(_ => rights.set(allowed) *> api(request))(rights.set)
            }
          }
          actor.get
            .bracket(_ => actor.set(Some(grant.subject)) *> run)(actor.set)
            .map(_.putHeaders(org.http4s.Header.Raw(org.typelevel.ci.CIString("Cache-Control"), "no-store")))
        }
      }
