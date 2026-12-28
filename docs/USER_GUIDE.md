# RetryAgain user guide

RetryAgain tracks failed transactions, schedules another delivery to a destination you choose and records each attempt. Use the console to answer three questions. What failed? What has RetryAgain tried? Has the application confirmed recovery?

[Sign in](#sign-in) · [Walk through your first retry](#walk-through-your-first-retry) · [Understand the results](#understand-the-results) · [Find a feature](#find-a-feature) · [Recover transactions](#recover-transactions) · [Troubleshoot](#troubleshoot)

## Sign in

**AWS pilot.** Open the [RetryAgain dashboard](https://d1mgjsic53d7bn.cloudfront.net/) from an approved network. Choose **Sign in with Cognito**. On your first visit, use the username and temporary password in your invitation, set a new password and follow the prompts to enroll an authenticator app. If you get a 403 before the sign-in page loads, check your network or VPN with the administrator.

**Local Docker demo.** Start the stack with `make local-up` from the project root. Run `make local-token`, open [the local console](http://127.0.0.1:4173) and paste the operator token. See the [local setup instructions](../README.md#quick-start) for prerequisites.

Your role controls which actions appear. **Viewers** can investigate outcomes. **Operators** can also inspect payloads, configure retries and take recovery actions. **Admins** can additionally manage users and API clients. The walkthrough requires an operator or admin.

## Walk through your first retry

In this exercise, a billing application reports a failed invoice. You will register the failure, watch a scheduler retry it and simulate a successful acknowledgment. The **No-op (discard)** callback records attempts without contacting a customer system. Use synthetic data and a dedicated test group.

| Step | Where to go | What you should see |
| --- | --- | --- |
| 1 | Callbacks | A saved destination named DemoDiscard |
| 2 | Retry policies | BillingService / InvoiceDemo |
| 3 | Schedulers | A stopped scheduler with one assigned policy |
| 4 | Submit message | A registered failure with zero attempts |
| 5 | Schedulers → Overview | At least one recorded no-op attempt |
| 6 | Overview → Prepare SUCCESS | The same transaction marked Passed |

### 1. Create a safe callback

1. In the left navigation, choose **Callbacks → New callback**.
2. Enter `DemoDiscard` in **Name** and select **No-op (discard)** under **Destination**.
3. Select **Save changes**. This destination needs no URL or credentials.

If a name is already in use, choose a fresh name and use it throughout the example. Avoid changing someone else's callback or policy.

### 2. Define when to retry

Choose **Retry policies → New policy**. Enter these values and select **Save changes**.

| Field | Value | Effect |
| --- | --- | --- |
| Service | `BillingService` | Matches the AWS pilot sender's authorization |
| Group | `InvoiceDemo` | Keeps the exercise separate from other billing policies |
| Callback | `DemoDiscard` | Records and discards each retry |
| Retry count | `3` | Allows three retry attempts after the initial failure |
| Expiry (seconds) | Leave blank | Keeps the exercise open without a deadline |
| Interval | **Fixed** | Uses the same delay for each retry |
| Interval (seconds) | `10` | Shortens the default 60-second interval for the demo |
| Business calendar | **Always available** | Allows delivery at any time |

A policy matches the **service and group together**. If this pair already exists, choose a new group. Keep the service name exactly as shown for the AWS demo.

### 3. Assign the policy and leave the scheduler stopped

1. Choose **Schedulers → New scheduler**. Enter `InvoiceDemoScheduler` and save.
2. In its row, choose **Assign**. Check **BillingService / InvoiceDemo** and save.
3. Confirm the group appears under **Assigned groups**. Leave the scheduler stopped for now so you can inspect the failure before it runs.

A scheduler can run several policies. A policy can belong to only one scheduler at a time. Saving **Assign** replaces the complete selection, so keep any other policies you still want checked.

### 4. Submit a failure

Your console sign-in authorizes you to manage retries. A **sender token** authorizes an application to submit messages for a particular service.

- **AWS pilot on the configured Mac.** From the project root, run `make aws-sender-token`. This uses the signed-in `megaphone-admin` AWS profile and copies a 15-minute BillingService token to the clipboard. If the session has expired, run `aws login --profile megaphone-admin` first. Other users should obtain a sender token from their application administrator.
- **Local Docker demo.** After loading the example below, use **Generate test token** on the submission page.
- **Other installations.** Use your application's authorized sender token and substitute its service name throughout the exercise. Keep tokens out of request JSON, audit reasons and screenshots.

1. Choose **Submit message**. Under **Sample failure → Policy**, select **BillingService / InvoiceDemo**.
2. Click **Replace with FAILED example** or **Load FAILED example**. This step updates **Request JSON** and generates a new UUID and timestamp. Check the service and group before sending.
3. Under **Receiver**, choose **HTTP · Direct**. Paste the token into **Sender token** or generate the local test token.
4. Choose **Submit message**. Expect **HTTP 202 · PENDING** for a new failure.
5. Choose **View transaction**. Note its UUID. You should see **0 / 3 attempts** and the invoice data under **Original payload**.

For a custom test, edit only `transactionPayload` in the generated example. It can hold JSON or a string such as XML, plain text or Base64. Keep the outer request valid JSON. For example, replace the payload value with `"<invoice id='INV-1001'/>"`. Keep metadata as a JSON object.

### 5. Start retries and inspect the attempt

1. Close the details and return to **Schedulers**. On **InvoiceDemoScheduler**, choose **Start** and confirm.
2. Open **Overview** and filter by `BillingService` and `InvoiceDemo`, or search for the exact UUID. The list refreshes every few seconds. If the first due time has already passed, the scheduler can pick up the failure immediately.
3. Open the row. Under **Attempt history**, look for **NO-OP · Discarded** and **DELIVERED**. Close and reopen the details to reload them.
4. After one attempt the counter reads **1 / 3**. If you wait, it can reach **3 / 3** and **EXHAUSTED**. Both are expected in this exercise.

**DELIVERED describes the callback. Passed describes the transaction.** A no-op callback cannot confirm that an invoice was processed. Even a real HTTP callback returning 200 only confirms delivery. The application must report `SUCCESS` for RetryAgain to mark the transaction **Passed**.

### 6. Simulate recovery

Use this step only for the demo or when the application has actually completed the work. A success acknowledgment ends retries for that identity.

1. Open the failed transaction in **Overview**, then choose **Prepare SUCCESS**. This opens **Submit message** with the original service, group and UUID. Leave those values unchanged. A success acknowledgment needs no payload.
2. Choose **HTTP · Direct**, supply a valid sender token again if needed and click **Submit message**. Do not load a new failure example.
3. Expect **HTTP 200 · RESOLVED**. Select **View transaction** and confirm **Passed**. Previous attempts remain visible. A late acknowledgment also resolves an exhausted failure.
4. Return to **Schedulers** and stop **InvoiceDemoScheduler** when finished. To repeat the exercise, load a fresh FAILED example with a new UUID.

**Try Kafka next.** Repeat step 4 with **Kafka · Asynchronous**. A **PUBLISHED** receipt means the broker accepted the message. Look in **Overview** for the processing result. The receiver transport controls how the failure enters RetryAgain. The callback controls where a later retry goes. You can keep the same no-op callback for either transport.

## Understand the results

| State | What it means | What to check or do |
| --- | --- | --- |
| PENDING | A retry is scheduled | Check the due time, calendar, scheduler and group pause status. |
| MANUAL | The transaction awaits approval | Use **Replay** or an eligible bulk retry. |
| QUEUED | The scheduler has queued the attempt | Wait for an executor to claim it. |
| EXECUTING | A callback is in progress | Check attempt history before taking further action. |
| EXHAUSTED | All allowed attempts have been used | Fix the cause, then authorize another attempt if safe. |
| EXPIRED | The deadline has elapsed | Review whether an expiry override is justified. |
| QUARANTINED | An operator has placed a hold | Check **Group audit** for the reason before release. |
| Passed / RESOLVED | The application reported success | No more retries will run for this transaction. |

**Attempts** counts tries already made against the current allowance. **Revision** advances when the retry record changes, including scheduling or operator actions. A record can show `0 / 3 attempts · Revision 2` before its first completed attempt. Refresh before repeating a rejected action because another operator or worker may have changed the record.

## Find a feature

| Console page | What you can do |
| --- | --- |
| **Overview** | Filter by service, group and state. Search by exact UUID or correlation ID. Open a row for the payload, attempt history and audit entries. |
| **Callbacks** | Configure HTTP, Kafka, Kinesis, SQS, SNS or no-op delivery. For Kafka choose a cluster alias or broker addresses and a topic. Use **Test connection** where available. |
| **Retry policies** | Choose fixed delay, exponential backoff, a custom sequence or manual approval. Set expiry and optional delivery windows, time zone and holidays. |
| **Schedulers** | Assign policies and start or stop polling. Stop a shared scheduler only when all assigned groups can wait. |
| **Submit message** | Submit FAILED or SUCCESS through HTTP or Kafka. Use synthetic payloads for testing. |
| **API clients** | Manage application registrations where enabled. The AWS pilot uses a Cognito sender. Local token generation depends on the demo issuer. |
| **Archives** | Preview and queue a one-time archive or schedule recurring runs. |
| **Users** | Assign viewer, operator or admin access by identity-provider subject. Creating a console role does not send a sign-in invitation. |
| **Bulk operations** | Monitor batches, review skipped items and inspect dead letters. |
| **Callback credentials** | Review configured aliases and edit assignments. Keep the underlying secret in deployment configuration. |
| **Alerts** | Create threshold rules, select notification callbacks and review recent notifications. |
| **Reports** | Review outcomes, recovery times and daily retry activity by service and group. Export **Daily CSV**. |

## Recover transactions

### Investigate a single failure

1. In **Overview**, search for the UUID. If you only know the failure code or time range, use **More filters**. Confirm the service and group before acting.
2. Open the row. Compare **Original payload**, attempt timestamps, destination type and outcome. Treat copied payloads as sensitive. Retention may remove the original payload.
3. Check **Group audit** for recent operator actions. Confirm that repeating the business operation is safe, especially after a timeout. The destination may have processed the first request.
4. For a manual or exhausted transaction, choose **Replay**, enter a reason and confirm. An exhausted transaction gets one additional attempt. A manual transaction uses its existing budget. An unpaused group and a running assigned scheduler are required for delivery.

Changes to a policy or callback apply to new registrations. Existing failures retain their saved delivery settings. Check the original configuration before assuming an edit will fix an older retry.

### Hold one transaction or pause a group

- **One transaction.** Open its details, choose **Quarantine** and record a reason. Scheduled and bulk retries skip held work. A callback already executing cannot be quarantined.
- **A whole group.** Open **Retry policies**, pause the affected group and record why. In-flight deliveries can finish. Resume when the destination is ready.
- **Release a hold.** Choose **Release** after resolving the issue. The saved calendar and remaining budget apply. Exhausted work still needs **Replay**.
- **Elapsed deadline.** If justified, choose **Override expiry** to set a new deadline 24 hours from now. Reopen the transaction and separately authorize release or replay. The override alone sends nothing.

### Retry a filtered set

1. Narrow **Overview** by service, group, state and time. Check the date field so you know whether you are filtering by occurrence or last attempt.
2. Select rows and choose **Retry selected**, or choose **Bulk retry all matching** to include every matching page. Changing filters clears the selection.
3. Review the matched and eligible counts. Choose batch size and delay based on the destination's capacity. Enter a reason shared by every retry and confirm within ten minutes.
4. Follow **Bulk operations** for processed, scheduled and skipped counts. Completion means the scheduling job finished. Check **Overview** for actual business recovery.
5. Use **Pause**, **Resume** or **Cancel** between batches if needed. Cancellation leaves previously scheduled retries in place.

For rejected messages, open **Bulk operations → Dead letters**. Review the reason, correct the underlying issue and choose **Reprocess** when available.

## Monitor and maintain

- **Alerts.** Choose **New rule**, scope it to a service or group, choose a signal and threshold, then select a notification callback. To test safely, use a no-op callback and **Oldest unresolved failure (seconds)**. Check **Recent notifications**. A no-op will record the notification without contacting anyone.
- **Reports.** Select a service, group and UTC date range. The end date is excluded. Outcomes reflect the current state of failures registered on each day. Attempt counts use the day each attempt started. Mean recovery measures registration to first success for resolved transactions.
- **Archives.** Under **Run once**, set the minimum age, choose **Preview**, review the eligible count and select **Run archive**. Under **Recurring schedule**, choose the minimum age and repeat interval, then **Save schedule**. Check **Recent runs**. Archiving moves completed history while keeping transaction identities and payloads in place. Payload retention is separate.

## Troubleshoot

| Symptom | Next step |
| --- | --- |
| 403 before the sign-in page | Connect from an approved network. Ask the administrator to check the IP allowlist if your address changed. |
| 401 submitting a message | Obtain a fresh sender token. The dashboard login and the sender token have different purposes. |
| 403 submitting a message | Compare the service in the JSON with the service authorized by the sender token. The pilot uses `BillingService`. |
| 404 submitting SUCCESS | Use **Prepare SUCCESS** on the original transaction. Check the service, group and UUID. |
| 409 submitting FAILED | An existing UUID has different content. Generate a new UUID for a new failure. For an exact replay, preserve the original message. |
| 422 submitting a message | Verify that the policy exists for the service and group. For Kafka, also check the service-to-topic mapping. |
| No attempt after the due time | Check scheduler assignment, running status, group pause, calendar, quarantine and expiry. Manual-only retries need approval. |
| DELIVERED but still open | Check whether the application reported SUCCESS for the same identity. Avoid replaying a potentially completed business action. |

## Further reading

[Callback and policy settings](CALLBACKS_AND_POLICIES.md) · [Callback credentials](CALLBACK_AUTH.md) · [Recovery operations](RECOVERY_OPERATIONS.md) · [Alerts](ALERTS.md) · [Kafka ingestion](KAFKA_INGRESS.md) · [Local HTTP callback demo](CONSOLE.md#test-a-successful-http-retry)
