package retryagain.common.access

import com.nimbusds.jwt.JWTClaimsSet

/** One provisioned machine client, bound to an OnPrem service by the deployment. */
final case class CognitoSender(issuer: String, clientId: String, service: String) extends CognitoProfile:
  require(issuer.matches("https://cognito-idp[.][a-z0-9-]+[.]amazonaws[.]com/[a-z0-9-]+_[a-zA-Z0-9]+"))
  require(clientId.matches("[a-zA-Z0-9]+") && service.nonEmpty)
  def grant(claims: JWTClaimsSet): AccessGrant =
    require(claims.getStringClaim("token_use") == "access")
    require(claims.getStringClaim("client_id") == clientId && claims.getSubject == clientId)
    require(claims.getStringClaim("scope").split(" ").contains("retryagain/submit"))
    AccessGrant(clientId, Set("retryagain.submit"), Some(service))
