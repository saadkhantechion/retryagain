package cucumber.features

import com.typesafe.config.ConfigFactory
import cucumber.state.ScenarioState.current
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.transport.CallbackSettings
import retryagain.smithy.api.callback.{HttpDestination, KafkaDestination}
import scala.util.Try

object CallbackSecuritySteps:
  val config = ConfigFactory.parseString("""
    http {
      basic {url="https://example.org/retry",type=basic,username=user,password=secret}
      bearer {url="https://example.org/retry",type=bearer,token=secret}
      key {url="https://example.org/retry",type=apiKey,header=X-Api-Key,value=secret}
      custom {url="https://example.org/retry",type=headers,headers={X-Site=test,X-Key=secret}}
      legacy {url="https://example.org/retry",authorization="Bearer secret"}
      oauth {url="https://example.org/retry",type=oauth2,tokenUrl="https://issuer.example.org/token",clientId=user,clientSecret=secret,scope=write}
      unsafe {url="https://example.org/retry",type=headers,headers={Idempotency-Key=secret}}
    }
    kafkaAuth {
      plain {bootstrapServers="broker:9093",type=PLAIN,username=user,password=secret}
      sha256 {bootstrapServers="broker:9093",type=SCRAM-SHA-256,username=user,password=secret}
      sha512 {bootstrapServers="broker:9093",type=SCRAM-SHA-512,username=user,password=secret}
      tls {bootstrapServers="broker:9093",type=TLS,caPem=trusted,certificatePem=certificate,privateKeyPem=private}
    }
    profiles.partner=external-profile
  """)

class CallbackSecuritySteps extends ScalaDsl with EN:
  private val settings = new CallbackSettings(CallbackSecuritySteps.config)
  When("I prepare HTTP credentials {word} for {string}") { (alias: String, url: String) =>
    val result = Try(
      settings.headers(
        HttpDestination(url, Some(alias)),
        req =>
          require(req.uri.toString == "https://issuer.example.org/token" && req.method == "POST")
          require(req.headers.firstValue("Authorization").orElse("") == "Basic dXNlcjpzZWNyZXQ=")
          "synthetic"
      )
    )
    current.credentialCheck = Some(result.toOption.exists { h =>
      alias match
        case "basic"  => h == Map("Authorization" -> "Basic dXNlcjpzZWNyZXQ=")
        case "key"    => h == Map("X-Api-Key" -> "secret")
        case "custom" => h == Map("X-Site" -> "test", "X-Key" -> "secret")
        case "oauth"  => h == Map("Authorization" -> "Bearer synthetic")
        case _        => h == Map("Authorization" -> "Bearer secret")
    })
    if Set("unsafe", "missing").contains(alias) || url != "https://example.org/retry" then assert(result.isFailure)
  }
  When("I prepare Kafka credentials {word} for {word} using {word}") {
    (alias: String, broker: String, protocol: String) =>
      val result = Try(
        settings.kafka(
          KafkaDestination(
            topic = "billing",
            bootstrapServers = Some(broker),
            securityProtocol = Some(protocol),
            authRef = Some(alias)
          )
        )
      )
      current.credentialCheck = Some(result.toOption.exists { p =>
        val expected = Map("plain" -> "PLAIN", "sha256" -> "SCRAM-SHA-256", "sha512" -> "SCRAM-SHA-512")
        p.getProperty("ssl.endpoint.identification.algorithm") == "https" &&
        (if alias == "tls" then
           p.getProperty("ssl.truststore.certificates") == "trusted" &&
           p.getProperty("ssl.keystore.certificate.chain") == "certificate" && p.getProperty(
             "ssl.keystore.key"
           ) == "private"
         else
           p.getProperty("sasl.mechanism") == expected(alias) && p.getProperty("sasl.jaas.config").contains("secret")
        )
      })
      if broker != "broker:9093" || protocol == "PLAINTEXT" then assert(result.isFailure)
  }
  Then("the credential check is {word}") { (value: String) =>
    assert(current.credentialCheck.contains(value.toBoolean))
  }
  Then("the credential catalog contains only reference metadata") { () =>
    val body = current.management.response.body
    assert(List("basic", "oauth2", "SCRAM-SHA-512", "partner").forall(body.contains))
    assert(List("secret", "private", "example.org", "broker:9093", "external-profile").forall(v => !body.contains(v)))
  }
