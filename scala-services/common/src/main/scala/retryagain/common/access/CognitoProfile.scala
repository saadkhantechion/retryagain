package retryagain.common.access

trait CognitoProfile:
  def issuer: String
  def clientId: String
  def grant(claims: com.nimbusds.jwt.JWTClaimsSet): AccessGrant
