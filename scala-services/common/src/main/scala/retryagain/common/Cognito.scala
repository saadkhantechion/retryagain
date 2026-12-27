package retryagain.common

import com.nimbusds.jwt.JWTClaimsSet
import com.typesafe.config.ConfigFactory
import scala.jdk.CollectionConverters.*
import java.util.UUID

final case class Cognito(issuer: String, domain: String, clientId: String, platform: Boolean) extends CognitoProfile:
  require(issuer.matches("https://cognito-idp[.][a-z0-9-]+[.]amazonaws[.]com/[a-z0-9-]+_[a-zA-Z0-9]+"))
  require(domain.matches("https://[a-zA-Z0-9-]+([.][a-zA-Z0-9-]+)+"))
  require(clientId.matches("[a-zA-Z0-9]+"))

  def grant(claims: JWTClaimsSet): AccessGrant =
    require(claims.getStringClaim("token_use") == "access" && claims.getStringClaim("client_id") == clientId)
    val groups = claims.getStringListClaim("cognito:groups").asScala.filter(_.startsWith("retryagain:"))
    require(groups.size == 1)
    if platform then
      require(groups.head == "retryagain:platform:admin")
      AccessGrant(claims.getSubject, Set("retryagain.platform"), None, None)
    else
      val parts = groups.head.split(":", -1)
      require(parts.length == 3 && Set("member", "bootstrap").contains(parts.last))
      val id = UUID.fromString(parts(1))
      require(id.toString == parts(1))
      val scopes = Set("retryagain.manage", "retryagain.user") ++
        Option.when(parts.last == "bootstrap")("retryagain.bootstrap")
      AccessGrant(claims.getSubject, scopes, None, Some(id))

object Cognito:
  def configured(platform: Boolean): Option[Cognito] =
    val c = ConfigFactory.load().getConfig("retryagain.auth")
    Option.when(c.hasPath("cognito") && !c.getConfig("cognito").isEmpty) {
      val profile = c.getConfig("cognito")
      Cognito(profile.getString("issuer"), profile.getString("domain"), profile.getString("client-id"), platform)
    }
