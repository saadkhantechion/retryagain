# Tenant registry and schema isolation

## MS12B registry

The standalone migrator creates the platform schema and runs [the platform baseline](../scala-services/migrator/src/main/resources/db/platform/V001__registration.sql) with a separate platform.flyway_schema_history. The existing public business schema and migration history remain unchanged.

Each row in platform.tenants reserves one lowercase DNS label. The immutable tenant UUID determines the schema name. For example, tenant ID 11111111-1111-1111-1111-111111111111 maps to tenant_11111111111111111111111111111111. Renaming a tenant or changing its subdomain preserves the schema name. The registry rejects invalid DNS labels and reserves www, app, api, admin, auth and docs for platform use.

Registration starts in PENDING. Only a pending registration can be deleted. An administrator can activate a pending tenant, suspend an active tenant and reactivate a suspended tenant. Repeating activation or suspension in the target state is safe. Only ACTIVE entries are returned by TenantService.resolveActive. The registry does not create or drop business schemas. Activation returns 409 until the tenant has a successful versioned migration. A suspended tenant cannot open a new business transaction. Deleting a pending registration leaves any provisioned schema intact.

## Platform administration

The SaaS-only `scala-services/platform` service owns the registry endpoints. Its separate `platform-console` proxies only /platform/ to that service. Tenant management keeps business operations under /management/ and does not expose registry operations. Shared tenant resolution and schema checks stay in common. Dedicated deployments require the registry tables and the standalone migrator, with no dependency on the platform service.

The [Smithy API](../scala-services/smithydef/src/main/smithy/platform-api-tenant.smithy) requires retryagain.platform. The existing management, client administration and sender scopes do not grant platform access. The platform scope alone does not grant access to policies or transactions.

Run `make localsaas-up` and use the separate 15-minute platform administrator token printed in demo mode. Open the [platform dashboard](CONSOLE.md#platform-dashboard) on port 4174 with that token. Use the operator token for tenant operations. For external authentication, configure this permission in the trusted issuer only for platform administrators.

| Method | Path | Result |
| --- | --- | --- |
| POST | /platform/tenants | 201 with the new pending registration |
| GET | /platform/tenants | 200 with tenants ordered by subdomain |
| GET | /platform/tenants/{id} | 200 with the registration and provisioned flag from the activation readiness check |
| PUT | /platform/tenants/{id} | 200 with the updated name and subdomain |
| POST | /platform/tenants/{id}/activate | 200 with ACTIVE status |
| POST | /platform/tenants/{id}/suspend | 200 with SUSPENDED status |
| DELETE | /platform/tenants/{id} | 204 after canceling a pending registration |

POST and PUT require Content-Type `application/json; version=1.0`. Create and update accept the following body.

```json
{
  "tenantName": "Acme Corporation",
  "subdomain": "acme"
}
```

An invalid definition returns 400, a missing tenant returns 404 and a duplicate subdomain or invalid lifecycle transition returns 409. A missing or invalid token returns 401 and an insufficient scope returns 403.

## MS12C provisioning

Run the standalone migrator before starting application services. It migrates platform first, registers the default tenant if absent and applies the same [business baseline](../scala-services/migrator/src/main/resources/db/migration/V001__registration.sql) independently to each registered tenant. Each schema has its own Flyway history. Rerunning the job validates existing migrations. If a tenant fails, the job attempts the remaining tenants and reports failures with their UUIDs. Fix the underlying problem and rerun before deploying.

The default UUID is `00000000-0000-0000-0000-000000000001`. The migrator activates this bootstrap registration after successful provisioning and preserves suspension. Other registrations require explicit activation.

1. Register the customer through the platform endpoint and retain the returned tenantId.
2. Run the migrator. For an existing local SaaS stack with current images, run `cd scala-services && docker compose -f ../local-saas-compose.yaml run --rm --no-deps migrator` from the project root.
3. Call POST /platform/tenants/{id}/activate with the platform token and versioned Content-Type.
4. For a dedicated installation, set RETRYAGAIN_TENANT_ID to that UUID consistently for the receiver, management, scheduler and executor. The default applies when unset.

**Existing installations** — The standalone migrator leaves previous public tables and Flyway history untouched. New tenant schemas start empty. The application no longer reads public business data. If you need the old records, plan and validate a separate data migration before switching services. Do not process old Kafka references against a new tenant.

## Transaction boundaries

The JDBC URL identifies the database. Each registry binds an immutable TenantContext and shares its service's connection pool. All business repositories use TenantDatabase. The tenant registry itself explicitly uses platform.tenants.

For each transaction, TenantDatabase checks the active UUID and the corresponding schema and USAGE permission. It uses PostgreSQL set_config with the transaction-local flag to select the verified schema. No user-supplied identifier enters the search path. There is no public fallback. Commit and rollback restore the prior path. Reads have explicit read-only transactions. Dashboard reads use a repeatable-read snapshot established before the lookup.

This isolates unqualified business queries. A database role with access to multiple schemas can still issue explicitly qualified queries. Use trusted application SQL and restrict schema creation and migration privileges.

## MS12D request authentication

Configure both HTTP services consistently. The issuer must sign a string claim named `tenantId` containing the registered UUID for operators, client administrators and senders. Reissue older tokens before rollout. Sender grants also require an exact service match. The local demo issuer uses the configured tenant for demo tokens and the registered application’s tenant for client credentials.

- **Dedicated** — Leave `RETRYAGAIN_TENANT_DOMAIN` unset. The UUID must match `RETRYAGAIN_TENANT_ID` (default `00000000-0000-0000-0000-000000000001`). The host does not select a tenant.
- **Shared HTTP** — Set `RETRYAGAIN_TENANT_DOMAIN=retryagain.test` for example. Preserve the original Host through the proxy. An active tenant registered as acme must use `acme.retryagain.test`, optionally with a port. The APIs ignore X-Forwarded-Host and X-Tenant-Id for routing.
- **Platform** — Use a separate token with `retryagain.platform` and omit `tenantId`. In shared mode use `admin.retryagain.test` for the registry.

The APIs check active status on each business request. Invalid credentials or a malformed UUID return 401. Missing business claims, inactive or unknown tenants, and hostname mismatches return 403. Registry lookup failures return 503. A request-scoped Cats Effect context supplies the verified tenant to each database transaction. The JDBC URL stays tenant-neutral.

## MS12E scheduling and delivery

Use the same deployment mode on both APIs, all scheduler replicas and every executor in the consumer group.

| Mode | Configuration | Worker scope |
| --- | --- | --- |
| Dedicated | Leave `RETRYAGAIN_TENANT_DOMAIN` empty and configure `RETRYAGAIN_TENANT_ID` | One active tenant. Use a separate internal topic for each dedicated stack. |
| Shared | Set `RETRYAGAIN_TENANT_DOMAIN` to the API base domain | All active registry entries share an internal topic and an executor group. |

Each scheduler replica refreshes membership on every poll, publication pass and retention sweep. Up to four tenants run concurrently per sweep. Each tenant owns its scheduler definitions, running flags and policy assignments. PostgreSQL row locks coordinate competing replicas within that schema. Expired execution leases return to the normal retry lifecycle. The relay reserves one reference per tenant per pass and acknowledges it only with a matching tenant and reservation token.

The Smithy execution reference carries a required `tenantId`. The consumer checks the Kafka key against the reference. The executor checks tenant availability, scope, policy, revision and outbox ownership in PostgreSQL before loading a payload. Restrict publication to trusted relay identities. Keep customer callback topics separate from internal execution topics. Key matching detects inconsistent records and does not authenticate producers.

Consumers skip suspended tenants so other messages can advance. Reactivation resets publication state on current queued references in that tenant’s schema. Duplicate references remain subject to the execution claim. Suspension cannot cancel a callback already sent. If its completion could not be recorded, lease recovery may retry it with the same tenant-scoped idempotency key.

**Upgrade** — Drain outstanding work using the old workers before switching both sides together. The new consumer skips legacy records missing the tenant UUID or carrying an incompatible key. The callback key also changes. Avoid mixed versions and check [destination settings](CALLBACKS_AND_POLICIES.md#executor-destinations) before enabling shared delivery.

## MS12G restart and replay

The PostgreSQL-only JUnit suite uses TenantDelivery.feature to exercise competing reservations, a worker stopping after a claim, expired and live leases, late completions, terminal success and replay through a fresh executor. Both tenants use the same transaction, policy, scheduler and execution UUIDs. Each example has one When step.

The separate `make tenant-recovery-demo` check runs the packaged services with a real Kafka broker. Two signed senders submit the same pair of transaction UUIDs under different tenant hosts with matching service and group names. The receiver stores four failures. Once the relay publishes all four, one sender resolves a single transaction while the executor is offline.

The check restarts the scheduler and starts the executor. It verifies three callbacks against the expected tenant paths, payloads, transaction UUIDs and distinct idempotency keys. It then replaces the executor with a fresh Kafka consumer group starting at the earliest offset. Both groups must commit four records with zero lag. Replaying them must leave the callback count, attempt history and terminal states unchanged.

These checks cover replay after a recorded outcome. A crash between an external side effect and recording that outcome can still lead to redelivery. Receivers should deduplicate by the stable delivery key.

## Functional tests

The runner rebuilds the platform and fixed fixture schemas only in retryagain_ftests. ScenarioState defaults to the bootstrap tenant. Ordinary feature files need no tenant steps. The @platform tag gives Tenant.feature an empty registry. The @isolation tag resets the default, Acme and Globex fixtures, each with its own migration history. Use `Given the current tenant is "acme"` to select the fixture for subsequent SQL and in-memory service calls. This sets the signed claim and host for functional tests. TenantAuthentication.feature also exercises conflicting credentials and concurrent calls through one shared route.

[TenantIsolation.feature](../scala-services/acceptance-tests/src/test/resources/cucumber/features/TenantIsolation.feature) uses a single When per example. The connection checks pin HikariCP to one physical connection and compare the PostgreSQL backend PID and search path across transaction boundaries.

## Implementation sequence

- MS12F provides the [platform dashboard](CONSOLE.md#platform-dashboard). MS12G verifies tenant isolation across worker restart and Kafka replay.

The registry alone is insufficient for shared customer traffic.
