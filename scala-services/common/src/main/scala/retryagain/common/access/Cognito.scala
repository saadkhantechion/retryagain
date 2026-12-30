package retryagain.common.access

import com.nimbusds.jwt.JWTClaimsSet
import com.typesafe.config.ConfigFactory
import scala.jdk.CollectionConverters.*

final case class Cognito(issuer: String, domain: String, clientId: String) extends CognitoProfile:
  require(issuer.matches("https://cognito-idp[.][a-z0-9-]+[.]amazonaws[.]com/[a-z0-9-]+_[a-zA-Z0-9]+"))
  require(domain.matches("https://[a-zA-Z0-9-]+([.][a-zA-Z0-9-]+)+"))
  require(clientId.matches("[a-zA-Z0-9]+"))

  def grant(claims: JWTClaimsSet): AccessGrant =
    require(claims.getStringClaim("token_use") == "access" && claims.getStringClaim("client_id") == clientId)
    val groups = claims.getStringListClaim("cognito:groups").asScala.filter(_.startsWith("retryagain:"))
    require(groups.size == 1)
    require(Set("retryagain:member", "retryagain:bootstrap").contains(groups.head))
    val scopes = Set("retryagain.manage", "retryagain.user") ++
      Option.when(groups.head == "retryagain:bootstrap")("retryagain.bootstrap")
    AccessGrant(claims.getSubject, scopes, None)

object Cognito:
  def configured: Option[Cognito] =
    val c = ConfigFactory.load().getConfig("retryagain.auth")
    Option.when(c.hasPath("cognito") && !c.getConfig("cognito").isEmpty) {
      val profile = c.getConfig("cognito")
      Cognito(profile.getString("issuer"), profile.getString("domain"), profile.getString("client-id"))
    }
