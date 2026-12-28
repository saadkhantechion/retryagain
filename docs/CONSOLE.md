# RetryAgain console

Start with the [user guide and guided demo](USER_GUIDE.md) for a walkthrough of the console.

## Platform dashboard

Run `make localsaas-up` and open [the platform dashboard](http://127.0.0.1:4174). Use the 15-minute platform administrator token from the terminal. On a shared deployment open the admin hostname and use a token with `retryagain.platform` and no tenant claim. The operator console remains separate.

1. Select **Register customer** and enter a customer name and unique subdomain. The registration starts in Pending.
2. Run the [standalone migration job](multi-tenancy.md#ms12c-provisioning). The local command in the drawer applies to all registered tenants.
3. Under **Onboarding**, select **Manage** and **Check readiness**. The API checks the latest versioned Flyway migration. When ready, choose **Activate tenant** and confirm.
4. Configure customer DNS and identity provider access separately. In shared mode the subdomain identifies the tenant host. Dedicated installations remain pinned to their configured UUID.

Search by customer name, subdomain or UUID. Select a status card to filter the directory. **Manage** also lets you edit a registration, cancel a pending registration, suspend access or reactivate a customer. Cancellation preserves any existing schema. Suspension cannot recall callbacks already sent.

When upgrading from the combined console, run `make localsaas-up` once to create the two new containers. The old tenant administration path has been removed. For later changes, run `make localsaas-update SERVICE=platform-console` or `make localsaas-update SERVICE=retry-platform-service` separately.

## Independent deployments

| Application | Local address | Backend | Scope |
| --- | --- | --- | --- |
| tenant-console | http://127.0.0.1:4173 | management on 8081 and receiver on 8080 | retryagain.manage for operations |
| platform-console | http://127.0.0.1:4174 | platform on 8083 | retryagain.platform |

Each directory owns its TypeScript entry point, package lock, Vite configuration and Nginx proxy. Use `make tenant-console-build` or `make platform-console-build` to produce the respective dist directory. The platform Vite server uses port 5174 and forwards /platform requests to 8083. Build its API with `cd scala-services && sbt --server platform/Docker/publishLocal`.

On-premises deployments can use `make console-up` with configured authentication. The dedicated Compose file omits both platform applications. The standalone migrator still provisions the registry and default tenant. SaaS deployments should route the admin hostname to platform-console and customer hostnames to tenant-console.

## Try it locally

From the project root, with Docker running and the Scala toolchain from scala-services/.sdkmanrc active, run `make console-demo`. The build uses Node in Docker. Python 3 and OpenSSL generate disposable credentials. Open the printed URL, normally [localhost port 4173](http://127.0.0.1:4173), and paste the temporary operator token into the sign-in form. It expires after 15 minutes. Ctrl-C removes the isolated project and its volumes. Restart the demo for a fresh token and data.

The demo seeds 36 synthetic transactions across three groups with HTTP, Kinesis and Kafka callbacks. Start with INV-8042 to inspect three failed attempts and request a replay. The demo runs the console, management API, HTTP receiver, migration job and database. Operator changes persist until cleanup. Starting a scheduler changes its requested state, and replay leaves work pending. To exercise real worker delivery with a synthetic billing service, run `make operator-demo` separately.

## Using the console

- **Overview** shows pending, queued and executing records together as backlog. Click a count to filter rows. Service, group and exact transaction UUID or correlation ID searches also narrow the counts. State selection affects rows only. Each page holds up to 25 transactions, ordered by latest change. Refresh to see external updates.
- **Transaction detail** shows the full UUID, state, due and expiry times, attempts and group audit. Replay requires an eligible exhausted transaction and a reason. The API checks the displayed revision again on submission. Refresh after a conflict.
- **Callbacks** lets you create, edit and delete HTTP, Kafka and Kinesis destinations. Use credential aliases only.
- **Retry policies** links a callback to a service and group with a fixed or exponential interval. Existing retries keep their snapshots. Pause or resume a group with an audited reason.
- **Schedulers** lets you create, rename, assign policies, start, stop or delete schedulers. Assignment replaces the full selection. Detach a policy before assigning it elsewhere.

## Submit a failed transaction

1. Sign in with the operator token. For an empty local stack, create a callback and a policy under Billing / Invoices. The disposable console demo already has this policy.
2. Open **Submit failure**. Paste a JSON envelope, drop one UTF-8 file up to 1 MiB, or select a policy and load an example. Loading an example replaces the editor contents and generates a fresh UUID and timestamp.
3. With local SaaS demo credentials, click **Generate test token** to fill the field for the service in the JSON. Repeat after changing services. See [authentication](authentication.md). Otherwise paste a sender token with retryagain.submit and a transactionServiceName claim matching the request. The local demo issues a separate Billing token. The sender token is held only on this page.
4. Select **Submit failure** to POST the editor text to /transactions with Content-Type application/json; version=1.0. The receiver expects the [TransactionEnvelope](../scala-services/smithydef/src/main/smithy/transactions.smithy) directly with transactionStatus FAILED and a non-null transactionPayload. No outer wrapper is needed.
5. A new failure returns 202 PENDING. An identical replay returns 200 with its existing state. Choose **View transaction** to filter Overview to the submitted UUID, service and group. No delivery workers run in the local SaaS stack.

## API clients

In local SaaS, choose **API clients → Registered applications → Generate token**. The console opens **Submit failure** with a 15-minute token for that client and a sample for its service. Review the group and request before submitting. Disabled clients cannot generate tokens. Each generation updates the last issuance time and records GENERATE_TOKEN in the audit history.

See [client administration](authentication.md) for registration, secret rotation, disabling and audit history. Local demo operators receive the additional retryagain.clients permission.

## Configured environment

Follow [access setup](ACCESS_AND_RETENTION.md) and supply the three RETRYAGAIN_AUTH variables. Run `make console-up` and sign in with a JWT carrying retryagain.manage. The browser keeps credentials in memory. Reloading, signing out or receiving a management 401 or 403 clears the session. Do not use a shared browser. The local Nginx profile serves the compiled frontend on loopback and proxies /management/ to management and /transactions to the receiver. Set CONSOLE_PORT to change the local port. For any remote deployment terminate TLS at a trusted ingress. Run `make console-down` to stop the console and both APIs while retaining PostgreSQL.

`make console-build` installs locked packages in a Node container, checks TypeScript and builds tenant-console/dist. For frontend development with local Node 22.12 or later, run `npm ci` and `npm run dev` in tenant-console. The Vite proxy targets localhost ports 8081 for management and 8080 for the receiver.

## API coverage

The [dashboard contract](../scala-services/smithydef/src/main/smithy/mgmt-api-recovery.smithy) defines GET /management/dashboard. Optional query parameters are service, group, search, state and a nonnegative offset. Results omit original payloads, metadata and destination credentials. Summary counts and rows share one database snapshot. See [operator actions](RECOVERY_OPERATIONS.md) for mutation semantics. DashboardApi.feature tests the API with PostgreSQL and in-memory http4s routes. Browser acceptance is manual.

## Tenant archives

Select **Archives** using a tenant operator token. Enter the minimum age in days and select **Preview**. Check the count and cutoff, then select **Run archive** to queue the job. The background worker continues after you close the console. The latest 20 runs show transaction, attempt and publication counts as well as failures. Transaction details still include archived history.

For a recurring run, set its minimum age and repeat interval in hours. Save to enable or update the schedule. **Disable** stops future runs. See [archive eligibility and recovery](ACCESS_AND_RETENTION.md#tenant-archive-jobs) for retry behavior and the distinction from payload redaction.
