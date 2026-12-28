# RetryAgain console

Start with the [user guide and guided demo](USER_GUIDE.md) for a walkthrough of the console.

## Alerts

In **Alerts**, create a rule for a signal and optional service/group scope. Select a saved callback and optionally escalate to another destination after a sustained breach. **Recent notifications** shows the last 100 delivery results. See the [local walkthrough and signal definitions](ALERTS.md).

## Bulk retry

1. In **Overview**, narrow the list by service, group, state or exact UUID or correlation ID. **More filters** adds an exact failure code, inclusive attempt bounds and a range by occurrence or last attempt. Choose a preset or local start and end times and select **Apply filters**. The end is exclusive. Presets use the time you apply them.
2. Check individual rows or use the header checkbox to select the page. Selection persists across pages. Changing filters clears the selection. Choose **Retry selected** or **Bulk retry all matching**. The latter includes every matching page, even if some rows are checked.
3. Review the matched and eligible counts. Pending and manual transactions are scheduled for the next eligible time. Exhausted transactions receive one additional attempt. Paused groups, expired transactions and work already queued, executing or resolved are excluded.
4. Choose a batch size (1–1,000) and minimum delay between batches (0–60,000 ms). Enter a reason of up to 500 characters and confirm within ten minutes. Every scheduled transaction records the same reason and operator in **Group audit**. Avoid secrets and customer data in the reason.
5. **Bulk operations** opens automatically. Follow the processed, scheduled and skipped counts, then inspect the per-transaction outcomes. Completion means scheduling has finished. An assigned running scheduler is required for callback delivery. Check **Overview** for business success.
6. Use **Pause** or **Resume** between batches. **Cancel** permanently stops remaining work. Existing scheduled callbacks continue. All controls require a reason.

Under **Bulk operations → Dead letters**, inspect the source and rejection reason. Fix the underlying issue before selecting **Reprocess**. Only eligible records can be requeued. The console never displays dead-letter payloads.

Run `make local-bulk-demo` for four fresh no-op transactions, two batches, pause and resume, and a second operation granting one extra attempt per transaction.

Operators and administrators can retry. Viewers can filter. [API details](RECOVERY_OPERATIONS.md#bulk-retry) describe concurrent changes and duplicate requests.

## Test a successful HTTP retry

Run `make local-up` with the default demo authentication. The stack registers a dedicated API client for the Python app in `retry-callback/app.py`. Its secret stays in the local callback credentials volume. The app exchanges that credential for a sender token on each delivery. It runs only on the Compose network.

Run `make local-http-demo` to create a new callback, policy, scheduler and sample failure. Alternatively, use the console.

1. Create an HTTP callback with URL `http://retry-callback:8080/retry`. Leave the authentication reference blank.
2. Create a policy for `BillingService` and a new group. Choose the HTTP callback and a short fixed interval.
3. Assign the policy to a scheduler and start it. Submit a FAILED example for the policy with a test sender token.
4. Open the transaction in Overview. Expect **Passed** and **HTTP 204** with **DELIVERED** in attempt history. When SUCCESS arrives before the HTTP response, the counter includes that delivery exactly once.

The callback accepts opaque bodies and simulates successful processing. It uses the transaction UUID, service and group headers to send a payload-free SUCCESS to the receiver. It returns 204 only after the receiver confirms RESOLVED. It rejects other services. To use another service, set `LOCAL_SENDER_SERVICE` when running `make local-up` and use that service for the policy. This simulator is for local testing only.

## Run a local no-op retry

1. Run **make local-up**, then **make local-token**. Open [the console](http://127.0.0.1:4173) and sign in with that token.
2. Under **Callbacks**, create a callback named Discard. Choose **No-op (discard)** and save. No URL or credentials are needed.
3. Under **Retry policies**, create a policy for BillingService and Invoices. Choose Discard, three retries and a fixed delay of five seconds. Leave expiry empty.
4. Under **Submit message**, select the policy and load its example. Choose **Generate test token** and submit. Expect 202 PENDING. Use a fresh example UUID for each new failure.
5. Under **Schedulers**, create a scheduler, choose **Assign**, select BillingService / Invoices and save. Start the scheduler.
6. Return to **Overview**. The table refreshes every three seconds. Open the row to see individual attempts. Close and reopen the detail to reload it.

The no-op executor discards the message and records DELIVERED with callback type noop. Only a success acknowledgment resolves the transaction. Without one, the example reaches EXHAUSTED after the third attempt. Stop the scheduler when finished. For a repeatable example, **make local-demo** exercises the same endpoints with a unique group and a two-second interval.

## Using the console

- **Overview** shows pending, queued and executing records together as backlog. Click a count to filter rows. Service, group and exact transaction UUID or correlation ID searches also narrow the counts. State selection affects rows only. Each page holds up to 25 transactions, ordered by latest change. Refresh to see external updates.
- **Transaction detail** shows the full UUID, state, due and expiry times, attempts and group audit. Replay requires an eligible manual or exhausted transaction and a reason. The API checks the displayed revision again on submission. Refresh after a conflict.
- **Callback credentials** lists configured aliases and their assignments. Choose **Edit assignment** to change a reference, then **Test connection** under **Callbacks**. See [authentication and connection checks](CALLBACK_AUTH.md).
- **Callbacks** supports HTTP, Kafka, Kinesis, SQS, SNS and no-op destinations. For Kafka, choose broker addresses or an existing cluster alias. See [connection settings and examples](CALLBACKS_AND_POLICIES.md).
- **Retry policies** links a callback to a service and group with a fixed interval, exponential backoff, custom sequence or manual-only release. Optionally restrict delivery using a [business calendar](CALLBACKS_AND_POLICIES.md#advanced-retry-policies). Existing retries keep their snapshots. Pause or resume a group with an audited reason.
- **Schedulers** lets you create, rename, assign policies, start, stop or delete schedulers. Assignment replaces the full selection. Detach a policy before assigning it elsewhere.

Operators and administrators can open a transaction in Overview to inspect and copy its **Original payload**. The panel shows the stored payload as text, including JSON, XML and Base64. Retention removes the payload without removing the attempt history.

## Submit a transaction message

Choose **HTTP · Direct** for the receiver response described below or **Kafka · Asynchronous** to publish through the authenticated bridge. Kafka returns **202 PUBLISHED** for both FAILED and SUCCESS after broker acceptance. Check Overview for the actual transaction state. The default local ingress service is BillingService. See [Kafka setup](KAFKA_INGRESS.md).

1. Sign in with the operator token. For an empty local stack, create a callback and a policy under BillingService / Invoices. The disposable console demo already has this policy.
2. Open **Submit message**. Paste a JSON envelope, drop one UTF-8 file up to 1 MiB, or select a policy and load an example. Loading an example replaces the editor contents and generates a fresh UUID and timestamp.
3. With local Docker demo credentials, click **Generate test token** to fill the field for the service in the JSON. Repeat after changing services. See [authentication](authentication.md). Otherwise paste a sender token with retryagain.submit and a transactionServiceName claim matching the request. The local demo issues a separate BillingService token. The sender token is held only on this page.
4. For HTTP, select **Submit message** to POST the editor text to /transactions with Content-Type application/json; version=1.0. The receiver expects the [TransactionEnvelope](../scala-services/smithydef/src/main/smithy/transactions.smithy) directly. FAILED requires a non-null transactionPayload. SUCCESS can omit the payload. No outer wrapper is needed.
5. A new failure returns 202 PENDING or 202 MANUAL. An identical replay returns 200 with its existing state. Choose **View transaction** to filter Overview to the submitted UUID, service and group. The local scheduler and executor process due retries once the scheduler is running.

6. Choose **Prepare SUCCESS for this transaction** in the editor or **Prepare SUCCESS** in an existing failed transaction’s details. This keeps the service, group and UUID and generates a fresh timestamp. Review the JSON, generate a sender token if needed and choose **Submit message**. Expect HTTP 200 RESOLVED and **Passed** in Overview.

## API clients

In local Docker, choose **API clients → Registered applications → Generate token**. The console opens **Submit message** with a 15-minute token for that client and a sample for its service. Review the group and request before submitting. Disabled clients cannot generate tokens. Each generation updates the last issuance time and records GENERATE_TOKEN in the audit history.

See [client administration](authentication.md) for registration, secret rotation, disabling and audit history. Local demo operators receive the additional retryagain.clients permission.

## Configured environment

Follow [access setup](ACCESS_AND_RETENTION.md) and supply the three RETRYAGAIN_AUTH variables. Run `make console-up` and sign in with a JWT carrying retryagain.manage. The browser keeps credentials in memory. Reloading, signing out or receiving a management 401 clears the session. Do not use a shared browser. The local Nginx profile serves the compiled frontend on loopback and proxies /management/ to management and /transactions to the receiver. Set CONSOLE_PORT to change the local port. For any remote deployment terminate TLS at a trusted ingress. Run `make console-down` to stop the console and both APIs while retaining PostgreSQL.

`make console-build` installs locked packages in a Node container, checks TypeScript and builds retry-console/dist. For frontend development with local Node 22.12 or later, run `npm ci` and `npm run dev` in retry-console. The Vite proxy targets localhost ports 8081 for management and 8080 for the receiver.

## API coverage

The [dashboard contract](../scala-services/smithydef/src/main/smithy/mgmt-api-recovery.smithy) defines GET /management/dashboard. Optional query parameters include service, group, search, state, failureCode, dateField, fromTime, toTime, minAttempts, maxAttempts and a nonnegative offset. Results omit original payloads, metadata and destination credentials. Summary counts and rows share one database snapshot. See [operator actions](RECOVERY_OPERATIONS.md) for mutation semantics. DashboardApi.feature tests the API with PostgreSQL and in-memory http4s routes. Browser acceptance is manual.

## Archives

Select **Archives** using a operator token. Enter the minimum age in days and select **Preview**. Check the count and cutoff, then select **Run archive** to queue the job. The background worker continues after you close the console. The latest 20 runs show transaction, attempt and publication counts as well as failures. Transaction details still include archived history.

For a recurring run, set its minimum age and repeat interval in hours. Save to enable or update the schedule. **Disable** stops future runs. See [archive eligibility and recovery](ACCESS_AND_RETENTION.md#archive-jobs) for retry behavior and the distinction from payload redaction.

## Quarantine and manual intervention

Open a failed transaction and choose **Quarantine** to hold it. Enter a reason for the audit log. Filter the overview by **QUARANTINED** to find held work, including transactions past their deadlines.

After fixing the underlying issue, choose **Release**. If the deadline elapsed, use **Override expiry** first and reopen the details. The new window lasts 24 hours. If no attempts remain after release, **Replay** authorizes one more attempt. See [recovery operations](RECOVERY_OPERATIONS.md) for eligibility and audit behavior.

## Reports

Open **Reports** to compare recovery outcomes with daily retry activity. The default range covers 30 UTC days including today. Choose a service, group and exclusive end date, then use **Daily CSV** to export the daily rows. The bars scale to the busiest day in the selected period. A dash in mean recovery indicates no recoveries. See [metric definitions](RECOVERY_OPERATIONS.md#recovery-reports).
