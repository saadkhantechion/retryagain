package retryagain.common

import com.nimbusds.jose.JOSEObjectType
import com.nimbusds.jose.JWSAlgorithm
import com.nimbusds.jose.JWSHeader
import com.nimbusds.jose.crypto.RSASSASigner
import com.nimbusds.jose.jwk.gen.RSAKeyGenerator
import com.nimbusds.jwt.JWTClaimsSet
import com.nimbusds.jwt.SignedJWT

import java.time.Instant
import java.util.Date
import java.util.UUID

object TestAccess:
  private val key        = new RSAKeyGenerator(2048).generate()
  private lazy val other = new RSAKeyGenerator(2048).generate()
  val access             = new AccessControl("https://issuer.test", "retryagain", key.toRSAPublicKey)

  private val pool = Cognito("https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Example","https://login.example.com","console",false)
  def console(enabled: Boolean, platform: Boolean): AccessControl =
    if enabled then AccessControl.forPool(pool.copy(platform=platform),key.toRSAPublicKey) else access
  lazy val senderAccess = AccessControl.forPool(CognitoSender(pool.issuer,"machine","BillingService",retryagain.domain.TenantContext.Default.tenantId),key.toRSAPublicKey)
  def header(
      identity: String,
      tenant: Option[String] = Some(retryagain.domain.TenantContext.Default.tenantId.toString)
  ): String =
    val now = Instant.now()
    val claims = new JWTClaimsSet.Builder()
      .issuer(if identity == "wrong issuer" then "https://other.test" else "https://issuer.test")
      .audience(if identity == "wrong audience" then "other" else "retryagain")
      .subject("test-user")
      .jwtID(UUID.randomUUID().toString)
      .claim("client_id", "test")
      .issueTime(Date.from(now.minusSeconds(30)))
      .expirationTime(Date.from(now.plusSeconds(if identity == "expired" then -1 else 600)))
      .claim(
        "scope",
        if identity == "platform admin" || identity == "bound platform" then "retryagain.platform"
        else if identity == "client admin" then "retryagain.manage retryagain.clients"
        else if identity == "tenant admin" then "retryagain.manage retryagain.users retryagain.clients"
        else if identity == "member" then "retryagain.manage retryagain.user"
        else if identity == "operator" then "retryagain.manage"
        else "retryagain.submit"
      )
    if identity != "platform admin" then tenant.foreach(id => claims.claim("tenantId", id))
    if identity == "future" then claims.notBeforeTime(Date.from(now.plusSeconds(3600)))
    if identity != "unbound" then
      claims.claim("transactionServiceName", if identity == "other service" then "Other" else "BillingService")
    if identity.startsWith("pool ") then
      val id = if identity == "pool other" then UUID.randomUUID().toString else tenant.get
      val group = "retryagain:" + id + ":"
      val groups = identity match
        case "pool platform" => java.util.List.of("retryagain:platform:admin")
        case "pool ambiguous" => java.util.List.of(group+"member",group+"bootstrap")
        case "pool bootstrap" => java.util.List.of(group+"bootstrap")
        case _ => java.util.List.of(group+"member")
      claims.issuer(pool.issuer).audience(java.util.Collections.emptyList[String]())
        .claim("client_id",if identity=="pool client" then "wrong" else pool.clientId)
        .claim("token_use",if identity=="pool id" then "id" else "access")
        .claim("scope","retryagain.users retryagain.manage")
        .claim("cognito:groups",groups)
      if identity=="pool expired" then claims.expirationTime(Date.from(now.minusSeconds(5)))
    if identity.startsWith("pool machine") then
      claims.subject("machine").claim("client_id","machine")
        .claim("scope",if identity=="pool machine missing scope" then "openid" else "retryagain/submit")
        .claim("token_use",if identity=="pool machine id" then "id" else "access")
        .claim("tenantId",null).claim("transactionServiceName",null).claim("cognito:groups",null)
    val typ = if identity == "ID token" || identity.startsWith("pool ") then "JWT" else "at+jwt"
    val jwt =
      new SignedJWT(new JWSHeader.Builder(JWSAlgorithm.RS256).`type`(new JOSEObjectType(typ)).build(), claims.build())
    jwt.sign(new RSASSASigner(if identity == "wrong key" || identity=="pool forged" then other else key))
    "Bearer " + jwt.serialize()
