package retryagain.receiver

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.IOLocal
import org.http4s.client.Client
import retryagain.api.*
import retryagain.contracts.OriginalJson
import retryagain.domain.*
import retryagain.persistence.TransactionRepository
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
    IOLocal(Option.empty[OriginalJson]).flatMap { local =>
      val registry = new ReceiverRegistryDefault:
        override lazy val dataSource: DataSource = sys.error("Unexpected database access")
        override lazy val requestBody            = local
        override lazy val repository: TransactionRepository = new TransactionRepository:
          def receive(command: Submission) = command match
            case Submission.Failure(key, _, _) if key.id == id => Right(Receipt.Registered)
            case _                                             => Left(Rejection.Conflict)

      registry.http.app
        .flatMap { app =>
          SimpleRestJsonBuilder(ReceiverService).client(Client.fromHttpApp(app)).resource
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
