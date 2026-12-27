package retryagain.receiver

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.IOLocal
import org.http4s.client.Client
import retryagain.common.FailedTransactionRepository
import retryagain.contracts.OriginalJson
import retryagain.domain.*
import retryagain.smithy.api.receiver.*
import smithy4s.Document
import smithy4s.http4s.SimpleRestJsonBuilder
import smithy4s.time.Timestamp

import java.util.UUID
import javax.sql.DataSource

object RegistryCheckMain extends IOApp.Simple:
  def run: IO[Unit] =
    val id = UUID.randomUUID()
    val input = TransactionEnvelope(
      "1.0",
      id,
      Timestamp.nowUTC(),
      ScopeName("BillingService"),
      ScopeName("InvoiceGeneration"),
      TransactionStatus.FAILED,
      transactionPayload = Some(Document.obj())
    )
    (for
      body  <- IOLocal(Option.empty[OriginalJson])
      scope <- retryagain.common.RequestTenant.create
    yield (body, scope)).flatMap { (local, scope) =>
      val registry = new ReceiverRegistryDefault:
        override lazy val requestTenant = scope
        override lazy val tenant        = TenantContext.Default
        override lazy val tenantAuthorization =
          new retryagain.common.TenantAuthorization(tenant, "", _ => IO.pure(Some("default")))
        override lazy val access                 = retryagain.common.TestAccess.access
        override lazy val dataSource: DataSource = sys.error("Unexpected database access")
        override lazy val requestBody            = local
        override lazy val repository: FailedTransactionRepository = new FailedTransactionRepository:
          def receive(command: Submission) = IO.pure(command match
            case Submission.Failure(key, _, _) if key.id == id => Right(Receipt.Registered)
            case _                                             => Left(Rejection.Conflict)
          )

      registry.http.app
        .flatMap { app =>
          val client = Client.fromHttpApp(app)
          val auth = org.http4s.Header.Raw(
            org.typelevel.ci.CIString("Authorization"),
            retryagain.common.TestAccess.header("sender")
          )
          val unversioned = org.http4s
            .Request[IO](org.http4s.Method.POST, org.http4s.Uri.unsafeFromString("/transactions"))
            .putHeaders(auth, org.http4s.Header.Raw(org.typelevel.ci.CIString("Content-Type"), "application/json"))
          val check = cats.effect.Resource.eval(client.status(unversioned).map(status => assert(status.code == 415)))
          val versioned = Client[IO] { req =>
            client.run(
              req.putHeaders(
                auth,
                org.http4s.Header.Raw(
                  org.typelevel.ci.CIString("Content-Type"),
                  s"application/json; version=${ReceiverService.version}"
                )
              )
            )
          }
          check.flatMap(_ => SimpleRestJsonBuilder(ReceiverService).client(versioned).resource)
        }
        .use { client =>
          for
            health <- client.health()
            _      <- IO(assert(health.body == "OK"))
            result <- client.submitTransaction(input)
            _      <- IO(assert(result.state == "PENDING"))
            error  <- client.submitTransaction(input.copy(transactionUUID = UUID.randomUUID())).attempt
            _      <- IO(assert(error.left.exists(_.isInstanceOf[PayloadConflict]), error))
            huge = input.copy(transactionPayload = Some(Document.fromString("x" * 1048576)))
            rejected <- client.submitTransaction(huge).attempt
            _        <- IO(assert(rejected.left.exists(_.isInstanceOf[TooLarge]), rejected))
            saved    <- local.get
            _        <- IO(assert(saved.isEmpty))
          yield ()
        }
    }
