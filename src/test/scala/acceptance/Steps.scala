package acceptance
import io.cucumber.scala.{EN,ScalaDsl}
import java.net.URI
import java.net.http.*
class Steps extends ScalaDsl with EN {
  private val id = java.util.UUID.randomUUID()
  private val time = java.time.Instant.now()
  private def send(status:String, amount:Int=10) = {
    val body = s"""{"contractVersion":"1.0","transactionServiceName":"BillingService","transactionGroupName":"InvoiceGeneration","transactionUUID":"$id","transactionTimestamp":"$time","transactionStatus":"$status","transactionPayload":{"amount":$amount}}"""
    val req = HttpRequest.newBuilder(URI.create("http://api:8080/v1/transactions")).header("Content-Type","application/json").POST(HttpRequest.BodyPublishers.ofString(body)).build()
    HttpClient.newHttpClient().send(req,HttpResponse.BodyHandlers.ofString())
  }
  Given("a new billing failure") { () => assert(send("FAILED").statusCode()==202) }
  When("the application reports success twice") { () =>
    (1 to 2).foreach(_ => assert(send("SUCCESS").statusCode()==200))
  }
  Then("submitting the failure again returns resolved") { () =>
    val res=send("FAILED")
    assert(res.statusCode()==200 && res.body()=="RESOLVED")
  }
  Then("changing the original payload returns conflict") { () => assert(send("FAILED",99).statusCode()==409) }
}