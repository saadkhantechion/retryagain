# Browser acceptance tests

Use Node 22.16+ and Docker Compose v2 for the local demo. From the repository root run `make e2e-install`. This installs the locked test dependencies and Chromium. Run `make e2e-report` to inspect the latest HTML report. Run `cd e2e-tests && npm run check` for TypeScript validation.

## Read-only smoke tests

For a running local demo use `make e2e-local`. The target reads the current operator token from the local issuer. Set LOCAL_STACK_NAME and CONSOLE_PORT to match the demo if customized.

For AWS use a validation operator with archive management access, an enrolled software authenticator and a network address allowed by the deployment. Supply E2E_USERNAME, E2E_PASSWORD and E2E_TOTP_SECRET (Base32) from a secret manager in a private shell. Do not use a personal authenticator. Configure the exact origins without trailing slashes.

```sh
export E2E_URL=https://your-validation-console.example.org
export E2E_COGNITO_ORIGIN=https://your-domain.auth.us-east-1.amazoncognito.com
make e2e-aws
```

Each test uses a fresh browser context. Cognito sign-in waits for a new TOTP window to avoid replay. The runner does not provision users. Revoke and delete temporary operators after testing. No persisted browser session, trace, video or screenshot is configured. Treat failure logs and reports as private because they can include page data. Avoid Playwright debug logging during authentication.

The smoke suite checks dashboard and archive navigation, history or its empty state, retention and both real previews. A separate test replaces only the purge preview with a synthetic eligible record, blocks purge submission and checks lowercase rejection, exact confirmation and cancellation.

## Optional schedule changes

On an exclusive validation target with no existing archive schedule, set E2E_SCHEDULE_TARGET to the exact console origin for a single run, for example
`E2E_SCHEDULE_TARGET="$E2E_URL" make e2e-aws`.
The test creates a 36500-day minimum age schedule, pauses it, changes the interval while paused, resumes it and removes it in cleanup. If interrupted, inspect the console for a leftover test schedule. The test does not wait for a timed dispatch. Weekly purge remains untouched.

## Local deletion test

Only use a new disposable Compose project and an empty database. Use a unique project name for each run. Ensure these loopback ports are free.

```sh
export LOCAL_STACK_NAME=ra-pw-$(date +%s)
export CONSOLE_PORT=14173 RECEIVER_PORT=18080 MANAGEMENT_PORT=18081 DEMO_FLOCI_PORT=14567
make local-up
E2E_SCHEDULE_TARGET=http://127.0.0.1:14173 E2E_DISPOSABLE_PROJECT="$LOCAL_STACK_NAME" make e2e-local
```

The fixture checks the ra-pw- project prefix, loopback console mapping, empty transactions and history, absent archive schedule and disabled 180-day purge policy. It inserts one resolved invoice and ages its archive marker after real browser-driven archiving. The browser submits the confirmed purge. PostgreSQL checks the marker, retained SUCCESS and RESOLVED states and removal of the archived attempt and publication. The database remains available for inspection. After verifying LOCAL_STACK_NAME identifies only this disposable project, remove its containers and volumes from scala-services with `docker compose -f ../local-compose.yaml --profile demo down --volumes`. Never reuse a shared database.

Playwright (Apache-2.0) and OTPAuth (MIT) are development dependencies only. Chromium is installed separately for testing. CI/CD integration remains backlogged.

## Timed EventBridge acceptance test

Run only on a dedicated validation pod with no other writers, no schedules, no active runs, an empty transaction table and automatic purge off. Unlike the ordinary schedule test, this test **resumes and removes a pre-provisioned schedule**. The operator must provision and clean up the fixture separately. No database credentials are needed by Playwright.

1. Seed a unique service, group and transaction UUID following the local invoice fixture. Use SUCCESS and RESOLVED with one published outbox item and one completed attempt. Backdate resolution by 30000 days so that only this synthetic transaction qualifies for the 29000-day test cutoff.
2. Using the deployed archive schedule name, group, target and invocation role, create a **disabled** rate(1 hour) schedule with flexible time window off. Set StartDate to an exact UTC minute about three minutes ahead and EndDate six minutes after that. Use the normal target input `{"source":"aws.scheduler","time":"<aws.scheduler.scheduled-time>","ageDays":36500}`. The window limits dispatch to a single occurrence.
3. Supply the AWS login variables above. From e2e-tests run only the timed case, substituting the actual start instant.

   ```sh
   E2E_TIMED_START="$START_UTC" E2E_SCHEDULE_TARGET="$E2E_URL" npx playwright test -g 'timed AWS archive'
   ```
4. Check the printed run ID against archive_runs joined to archive_entries for the seeded service, group and UUID. Confirm actor eventbridge, counts of one each and a matching Lambda invocation in CloudWatch. The test checks the console history, then requires a zero preview. It never clicks Run archive.
5. Confirm schedule removal even on failure. Revoke test access and remove only the disposable fixture by scoped identity, retaining the run audit record. Do not trigger a global purge to clean up.

## Timed AWS purge acceptance test

This opt-in test permanently deletes archived delivery history. Use only an isolated, disposable validation database with no other writers. A service name cannot isolate a global purge. The browser relies on separate trusted fixture preparation and AWS schedule timing. Do not run this case on a shared deployment.

1. Verify empty transactions and archive entries, no active runs or schedules, and a disabled 180-day policy. Seed one uniquely scoped resolved invoice with one published delivery and completed attempt. Archive it through management and save its run UUID. Check a zero purge preview, then backdate only its marker to 181 days. Recheck that the invoice is the sole archived transaction.
2. Set the login variables above. Set E2E_DISPOSABLE_PURGE_TARGET to the exact HTTPS origin, E2E_FIXTURE_ARCHIVE_ID to the completed archive run UUID and E2E_PURGE_START to a UTC minute about three minutes ahead. From e2e-tests run `npx playwright test -g 'timed AWS purge'`. The test checks the latest archive run, policy and counts before enabling weekly purge through the UI.
3. During the test, verify the newly created schedule targets the expected archive function with source purge.scheduler, Scheduler time substitution and ageDays 180. Verify a weekly rate and a first occurrence seven days away. Using an authorized AWS operator, change the start to E2E_PURGE_START and the end to six minutes later, with flexible window off and zero retries. Preserve the generated target and role. The browser waits for a new scheduled run, checks its counts and a zero preview, then pauses the policy.
4. Even after a failed test, confirm the database policy is disabled and remove the test schedule. Compare the run ID against the purge marker and the UUID derived from the scheduled instant. Check Lambda logs, SUCCESS and RESOLVED, and zero remaining delivery rows before removing scoped fixture data and revoking test access. Keep the run audit history.

## Paused archive schedule across runtime deployments

Use an exclusive AWS validation pod with no archive schedule and automatic purge off. Supply the AWS login variables above and set E2E_SCHEDULE_TARGET to the same origin. From e2e-tests run `E2E_REDEPLOY_PHASE=before npx playwright test -g 'runtime redeployment'`. This leaves a paused 43-hour schedule with a 36500-day cutoff after verifying zero eligible transactions. Save the Scheduler GetSchedule response. Deploy a new runtime version, wait for completion and compare the entire response, including the modification time. Only after confirming this is the same disposable schedule, run `E2E_REDEPLOY_PHASE=after npx playwright test -g 'runtime redeployment'` to verify the persisted values and remove it. On interruption check for a leftover test schedule before rerunning.
