# Authentication and API clients

## Access model

Register a client for an application and environment. Grant it a service name and scopes. A retry policy controls delivery for a service and group. Creating or editing a policy does not issue credentials. For example, billing-client can submit InvoiceGeneration and RefundProcessing under BillingService. A new group under BillingService automatically falls within that grant. OrderService requires its own grant. Multiple clients can represent the same service when separate audit and revocation are useful.

| Identity | Grant | Responsibility |
| --- | --- | --- |
| Application | retryagain.submit plus one exact transactionServiceName | Report transactions for that service |
| Operator | retryagain.manage | Manage configuration and inspect recovery |
| Client administrator | retryagain.manage and retryagain.clients | Provision and revoke application access |

The receiver already validates the signed service claim against the submitted service. An invalid or expired token yields 401. A valid token with insufficient scope or a different service yields 403. Missing retry configuration is a separate 422. See [current verification settings](ACCESS_AND_RETENTION.md).

## Client credentials flow

Use [OAuth client credentials](https://www.rfc-editor.org/rfc/rfc6749.html#section-4.4) for confidential applications. The identity provider issues short-lived [JWT access tokens](https://www.rfc-editor.org/rfc/rfc9068.html). A client obtains its token over TLS and caches it in memory until shortly before expiry. Coordinate concurrent renewals and bound retries. Never send the client secret to the receiver or put it in browser code.

~~~mermaid
sequenceDiagram
    participant Admin as Client administrator
    participant M as Management API
    participant IdP as Authorization server
    participant C as Billing application
    participant R as Receiver
    Admin->>M: Register billing-client for BillingService
    M->>IdP: Provision client and service mapping
    IdP-->>M: Client ID and one-time credential
    M-->>Admin: Deliver credential to application secret store
    C->>IdP: Authenticate client and request retryagain.submit
    IdP-->>C: Signed access token scoped to BillingService
    C->>R: POST /transactions with bearer token
    R->>R: Verify token, service and policy
    R-->>C: 202 for a newly registered failure
    C->>IdP: Obtain another access token before expiry
~~~

The issuer derives the service claim from the administrator's mapping. Clients cannot choose it in a token request. Configure RS256, at+jwt, issuer, audience, subject, client_id, jti, iat, exp, scope, tenantId and transactionServiceName. Derive tenantId from the application registration. See [tenant authentication](multi-tenancy.md#ms12d-request-authentication). Verify nbf when present. Both APIs accept a pinned public key or a configured JWKS URL. The URL comes from deployment configuration. Never take it from a token. See [verification settings](ACCESS_AND_RETENTION.md).

## API clients in local SaaS

1. Run `make localsaas-up` with demo authentication. Sign in with the newly printed operator token. It carries both management and client administration permissions.
2. Open **API clients**. Register `billing-app` for `BillingService`. IDs contain letters, digits, underscores and hyphens, start with a letter or digit and have at most 64 characters. The issuer reserves `local-console`. A service assignment is immutable. Disable a client and register a new ID to switch services.
3. Save the one-time secret in your application secret store before dismissing it. For local testing, the following Python example prompts without echoing it and keeps the bearer token in memory.

```python
import base64, getpass, json, urllib.request
credential = "billing-app:" + getpass.getpass("Client secret ")
request = urllib.request.Request(
    "http://127.0.0.1:4173/oauth/token",
    data=b"grant_type=client_credentials",
    headers={"Authorization": "Basic " + base64.b64encode(credential.encode()).decode()},
)
with urllib.request.urlopen(request, timeout=5) as response:
    token = json.load(response)["access_token"]
# Use "Bearer " + token as the Authorization header on POST /transactions.
```

The local token lasts 900 seconds. Request a fresh token before expiry. The application can use it across policies for the assigned service. **Last token issued** measures successful exchanges, not receiver traffic. The issuer assigns retryagain.submit and rejects requests for other scopes.

Choose **Rotate**, save the new secret and deploy it. Both secrets work during overlap. Choose **Retire old secret** after confirming the new credential works. **Disable** stops new exchanges for both secrets. Already issued JWTs remain valid until expiry. Retire compromised secrets before enabling the client again. Refresh the directory after a conflict. A lost secret cannot be retrieved.

### Management contract

All routes require both scopes. POST requests use `application/json; version=1.0`. See [Smithy](../scala-services/smithydef/src/main/smithy/mgmt-api-clients.smithy).

| Request | Payload or result |
| --- | --- |
| GET /management/api-clients | Client metadata and latest 100 administration events, newest first |
| POST /management/api-clients | Send clientId and transactionServiceName. HTTP 201 returns client and clientSecret. |
| POST /management/api-clients/{clientId} | Send action (ROTATE, RETIRE, DISABLE or ENABLE) and current revision. Only ROTATE returns a new secret. Stale or incompatible changes return 409. |

The local provider stores random secret digests, grant metadata and actor-stamped changes in the local-clients Docker volume. Registration and changes replace the local snapshot atomically. This single-process development provider has no production durability guarantee. No private signing key or plaintext client secret is stored in that volume. Restarting with `make localsaas-up` preserves client credentials and replaces the demo signing key. Use `make clients-demo` for an isolated check with two groups, denial for another service, secret and signing key rotation, renewal, audit and disable.

## Customer-owned identity providers

Provision applications and rotate their credentials directly in the customer's provider. Configure the issuer, audience, service claim, scopes and verification settings on both APIs. The local OAuth endpoint is disabled in external mode. The management adapter is restricted to the internal demo issuer. With external auth it returns 503 to an authorized client administrator. Direct Keycloak administration and immediate token revocation remain outside this implementation.

For managed deployments, evaluate Keycloak behind the management API. Self-hosted customers may use their own issuer and provision clients there. Keep the provider integration optional and verify claim compatibility. The APIs bind the verified tenant to business queries. [Worker routing](multi-tenancy.md#ms12e-scheduling-and-delivery) carries tenant identity through Kafka and execution. Verify cross-tenant restart recovery before shared hosting.

## Local development today

Run `make localsaas-up` without external auth settings. Sign in with the printed operator token, open **Submit failure**, prepare a request, then select **Generate test token**. The button fills the sender field without submitting or editing the request. Generate again after changing services. Both types of token last 15 minutes. Run the startup target again and sign in again after operator expiry. Startup rotates the key and invalidates previous tokens.

Only the loopback local SaaS console proxies the internal issuer. The test-token helper accepts the current demo operator token, receives only the service name and issues only retryagain.submit. Its RSA private key lives in process memory. The public key and temporary startup tokens are held on container tmpfs. Do not expose this stack outside a trusted development machine. External auth disables issuance. The ordinary console and production APIs have no token-generation route. LOCAL_SENDER_SERVICE only affects the optional sender token printed for command-line use.

## Tenant roles

**Users** manages membership in the selected tenant schema. Create the identity in the identity provider first. Use its stable subject (sub), never a password or access token. GET /management/users lists entries. PUT /management/users accepts a complete membership with Content-Type application/json; version=1.0.

```json
{"subject":"example-subject","role":"viewer","enabled":true}
```

| Role | Permissions |
| --- | --- |
| viewer | Read operational data, configuration and version history |
| operator | Viewer access plus configuration, scheduling, recovery and archive changes |
| admin | Operator access plus tenant users and API client administration |

GET /management/me reports effective permissions. A user cannot edit their own membership. The server checks tenant status, hostname and membership on each directory-backed request. Disabling an entry takes effect on the next request. Each tenant trusts one identity provider at a time. Review existing subjects before switching providers.

In manual mode, tokens with retryagain.manage and retryagain.user use membership checks. Existing signed automation tokens with retryagain.manage alone retain operator rights. Additional retryagain.users and retryagain.clients scopes independently grant their administrative permissions. Directory changes do not revoke these scope-only credentials. The local SaaS demo operator has both administrative scopes. The receiver still requires a separate sender grant.

## Cognito console login

Use an existing Cognito user pool with a separate public app client for each console. Enable authorization code and openid, with no client secret. Register each exact console HTTPS origin with a trailing slash as both callback and logout URL, including each tenant hostname. Allow the API to reach the user pool JWKS endpoint. See the [authorization endpoint](https://docs.aws.amazon.com/cognito/latest/developerguide/authorization-endpoint.html) and [access token claims](https://docs.aws.amazon.com/cognito/latest/developerguide/amazon-cognito-user-pools-using-the-access-token.html).

Add the following optional cognito object under auth in the relevant CDK runtime JSON. Keep the existing issuer, audience and jwks fields for the sender and other services. Supply the corresponding platform client ID in the platform runtime.

```json
{
  "cognito": {
    "issuer": "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Example",
    "domain": "https://example.auth.us-east-1.amazoncognito.com",
    "clientId": "exampleclientid"
  }
}
```

CDK passes RETRYAGAIN_COGNITO_ISSUER, RETRYAGAIN_COGNITO_DOMAIN and RETRYAGAIN_COGNITO_CLIENT_ID only to management or platform and permits the configured login origin in the ingress connect-src policy. Omit all three for manual login. A custom reverse proxy must allow this origin in connect-src too. The local Compose stack uses manual mode.

1. Give the initial tenant administrator the Cognito group retryagain:<tenant-uuid>:bootstrap using the canonical lowercase UUID. This grants admin access only when the subject has no directory entry.
2. Assign other users retryagain:<tenant-uuid>:member. Use **Users** to add their subjects and choose roles. Establish a second admin before removing bootstrap access. A second admin can register the first admin as a regular directory user.
3. Give platform administrators retryagain:platform:admin on their platform identity. Each identity must have exactly one retryagain: group. Use separate identities for platform and tenant operations. Group changes require a newly issued token.

The console discovers public settings at /management/login or /platform/login. It uses PKCE with a single-use state and a ten-minute callback window. Only temporary login state goes into session storage. The access token stays in memory and expiry requires sign-in again. Sign out clears the console session and redirects to Cognito logout. Existing access tokens can remain valid until expiry. The API verifies the signature, issuer, time bounds, token_use, client_id and group. With Cognito enabled, the console API accepts only that profile. Cognito login grants no sender permission.

Run node --test scripts/console-login.test.mjs with Node 24 for simulated authorization checks. For live verification, sign in as bootstrap, add a viewer, confirm writes are denied, disable the viewer and check the next request. Verify a different tenant hostname refuses access, then test platform login and logout separately.
