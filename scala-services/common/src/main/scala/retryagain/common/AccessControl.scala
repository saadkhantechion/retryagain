package retryagain.common

import cats.effect.IO
import com.nimbusds.jose.JWSAlgorithm
import com.nimbusds.jose.crypto.RSASSAVerifier
import com.nimbusds.jwt.SignedJWT
import com.typesafe.config.ConfigFactory
import org.http4s.Header
import org.http4s.Request
import org.http4s.Response
import org.http4s.Status
import org.typelevel.ci.CIString

import com.nimbusds.jose.JWSHeader
import com.nimbusds.jose.jwk.{JWKMatcher, JWKSelector, RSAKey}
import com.nimbusds.jose.jwk.source.JWKSourceBuilder
import com.nimbusds.jose.proc.SecurityContext
import com.nimbusds.jose.util.DefaultResourceRetriever
import java.net.URI
import java.security.KeyFactory
import java.security.interfaces.RSAPublicKey
import java.security.spec.X509EncodedKeySpec
import java.time.Instant
import java.util.{Base64, UUID}
import scala.util.Try

final case class AccessGrant(subject: String, scopes: Set[String], service: Option[String], tenantId: Option[UUID])

final class AccessControl private (
    issuer: String,
    audience: String,
    resolve: JWSHeader => RSAPublicKey,
    profile: Option[CognitoProfile] = None
):
  require(issuer.nonEmpty && audience.nonEmpty)
  def this(issuer: String, audience: String, key: RSAPublicKey) =
    this(issuer, audience, _ => key, None)
    require(key.getModulus.bitLength >= 2048)

  private def authenticate(request: Request[IO], now: Instant): Option[AccessGrant] =
    val values = request.headers.headers.filter(_.name == CIString("Authorization"))
    values match
      case List(header) if header.value.regionMatches(true, 0, "Bearer ", 0, 7) && header.value.length <= 8192 =>
        Try {
          val jwt = SignedJWT.parse(header.value.drop(7))
          val h   = jwt.getHeader
          require(h.getAlgorithm == JWSAlgorithm.RS256 && h.isBase64URLEncodePayload)
          if profile.isEmpty then require(Option(h.getType).exists(t => t.toString.equalsIgnoreCase("at+jwt")))
          val key = resolve(h)
          require(key.getModulus.bitLength >= 2048)
          require(jwt.verify(new RSASSAVerifier(key)))
          val claims = jwt.getJWTClaimsSet
          require(issuer == claims.getIssuer)
          require(claims.getExpirationTime.toInstant.isAfter(now) && !claims.getIssueTime.toInstant.isAfter(now))
          require(Option(claims.getNotBeforeTime).forall(date => !date.toInstant.isAfter(now)))
          require(!claims.getSubject.isBlank)
          profile match
            case Some(provider)       => provider.grant(claims)
            case None =>
              require(claims.getAudience.contains(audience))
              require(
                !claims.getSubject.isBlank && !claims.getJWTID.isBlank && !claims.getStringClaim("client_id").isBlank
              )
              val scopes = Option(claims.getStringClaim("scope")).getOrElse("").split(" ").toSet
              AccessGrant(
                claims.getSubject,
                scopes,
                Option(claims.getStringClaim("transactionServiceName")).filterNot(_.isBlank),
                Option(claims.getStringClaim("tenantId")).map { value =>
                  val id = UUID.fromString(value)
                  require(value.equalsIgnoreCase(id.toString))
                  id
                }
              )
        }.toOption
      case _ => None

  def login(path: String): org.http4s.HttpRoutes[IO] =
    org.http4s.HttpRoutes.of[IO] {
      case req if req.method == org.http4s.Method.GET && req.uri.path.renderString == path =>
        val body = profile
          .collect { case p: Cognito => p }
          .fold("{}")(p => s"""{"domain":"${p.domain}","clientId":"${p.clientId}"}""")
        IO.pure(
          Response[IO]()
            .withEntity(body)
            .putHeaders(
              org.http4s.headers.`Content-Type`(org.http4s.MediaType.application.json),
              Header.Raw(CIString("Cache-Control"), "no-store")
            )
        )
    }

  def authorize(request: Request[IO], scope: String)(run: AccessGrant => IO[Response[IO]]): IO[Response[IO]] =
    IO.blocking(authenticate(request, Instant.now())).flatMap { result =>
      result match
        case None =>
          IO.pure(
            Response[IO](Status.Unauthorized)
              .putHeaders(Header.Raw(CIString("WWW-Authenticate"), "Bearer"))
          )
        case Some(grant) if grant.scopes.contains(scope) => run(grant)
        case _                                           => IO.pure(Response[IO](Status.Forbidden))
    }

object AccessControl:
  def console(platform: Boolean): AccessControl =
    Cognito.configured(platform) match
      case None    => configured
      case Some(p) => remote(p.issuer, p.clientId, URI.create(p.issuer + "/.well-known/jwks.json"), Some(p))

  private[common] def forPool(p: CognitoProfile, key: RSAPublicKey): AccessControl =
    new AccessControl(p.issuer, p.clientId, _ => key, Some(p))

  def receiver: AccessControl =
    val conf = ConfigFactory.load()
    val auth = conf.getConfig("retryagain.auth")
    if auth.hasPath("sender-service") then
      require(conf.getString("retryagain.tenant-domain").isEmpty)
      val sender = CognitoSender(
        auth.getString("issuer"),
        auth.getString("audience"),
        auth.getString("sender-service"),
        UUID.fromString(conf.getString("retryagain.tenant-id"))
      )
      remote(sender.issuer, sender.clientId, URI.create(sender.issuer + "/.well-known/jwks.json"), Some(sender))
    else configured

  def configured: AccessControl =
    val config   = ConfigFactory.load().getConfig("retryagain.auth")
    val issuer   = config.getString("issuer")
    val audience = config.getString("audience")
    val endpoint = if config.hasPath("jwks") then config.getString("jwks") else ""
    if endpoint.isEmpty then
      val der = Base64.getDecoder.decode(config.getString("public-key"))
      val key = KeyFactory.getInstance("RSA").generatePublic(new X509EncodedKeySpec(der)).asInstanceOf[RSAPublicKey]
      new AccessControl(issuer, audience, key)
    else
      val uri = URI.create(endpoint)
      require(uri.getHost != null && uri.getUserInfo == null && uri.getFragment == null)
      require(
        uri.getScheme == "https" || (issuer == "https://demo.invalid" && endpoint == "http://local-issuer:8082/jwks")
      )
      remote(issuer, audience, uri, None)

  private def remote(
      issuer: String,
      audience: String,
      uri: URI,
      profile: Option[CognitoProfile]
  ): AccessControl =
    val source = JWKSourceBuilder
      .create[SecurityContext](uri.toURL, new DefaultResourceRetriever(2000, 2000, 262144))
      .cache(300000L, 3000L)
      .rateLimited(5000L)
      .build()
    new AccessControl(
      issuer,
      audience,
      (header: JWSHeader) =>
        require(Option(header.getKeyID).exists(_.nonEmpty))
        val matches = source.get(new JWKSelector(JWKMatcher.forJWSHeader(header)), null)
        require(matches.size == 1)
        val key = matches.get(0).asInstanceOf[RSAKey]
        require(!key.isPrivate)
        key.toRSAPublicKey
      ,
      profile
    )
