package retryagain.messaging

import com.typesafe.config.ConfigFactory
import org.junit.Assert.*
import org.junit.Test
import java.util.{Base64, Properties}
import java.nio.charset.StandardCharsets

class ExecutionSecurityTest:
  private def configured(settings: String): Properties =
    val props = new Properties()
    ExecutionSecurity.configure(props, ConfigFactory.parseString(settings))
    props

  @Test def localComposeUsesNoCredentials(): Unit =
    assertTrue(configured("protocol=PLAINTEXT").isEmpty)

  @Test def rejectInsecureAndIncompleteConfigurations(): Unit =
    for config <- List(
        "protocol=PLAINTEXT,password=test",
        "protocol=SASL_PLAINTEXT",
        "protocol=SASL_SSL,username=test,password=test,ca=YWJj",
        "protocol=SASL_SSL,username=test,password=\"\",ca=SYSTEM"
      )
    do assertThrows(classOf[IllegalArgumentException], () => { configured(config); () })
    assertThrows(classOf[com.typesafe.config.ConfigException.Missing], () => {
      configured("protocol=SASL_SSL,username=test,ca=SYSTEM")
      ()
    })

  @Test def verifyIdentityAndPreserveCredentialEscaping(): Unit =
    val props = configured("""protocol=SASL_SSL,username=executor,password="abc\"xyz",ca=SYSTEM""")
    assertEquals("SASL_SSL", props.getProperty("security.protocol"))
    assertEquals("PLAIN", props.getProperty("sasl.mechanism"))
    assertEquals("https", props.getProperty("ssl.endpoint.identification.algorithm"))
    assertTrue(props.getProperty("sasl.jaas.config").contains("""password="abc\"xyz";"""))
    assertFalse(props.containsKey("ssl.truststore.certificates"))

  @Test def decodePrivateTrustAnchor(): Unit =
    val pem = "-----BEGIN CERTIFICATE-----\nexample\n-----END CERTIFICATE-----\n"
    val encoded = Base64.getEncoder.encodeToString(pem.getBytes(StandardCharsets.US_ASCII))
    val props = configured(s"""protocol=SASL_SSL,username=scheduler,password=test,ca="$encoded" """)
    assertEquals("PEM", props.getProperty("ssl.truststore.type"))
    assertEquals(pem, props.getProperty("ssl.truststore.certificates"))
