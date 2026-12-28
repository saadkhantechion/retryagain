Feature: Recovery reports

  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint) VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','BillingCallback',
        '{"http":{"url":"https://billing.example.com"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,paused)
      SELECT svc,g,1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'{"fixed":{"intervalSeconds":30}}',g='Invoices'
      FROM (VALUES ('Billing','Invoices'),('Billing','Refunds'),('Orders','Invoices')) AS scopes(svc,g);
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,
        '{"contractVersion":"1.0","transactionCorrelationId":"trace-42"}',now(),'FAILED' FROM policies;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,attempts,state,due)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,3,
        CASE WHEN grp='Refunds' THEN 3 ELSE 0 END,
        CASE WHEN grp='Refunds' THEN 'EXHAUSTED' WHEN service='Orders' THEN 'QUEUED' ELSE 'PENDING' END,
        CASE WHEN grp='Invoices' AND service='Billing' THEN now() END FROM policies;
      """
    Given the follow sql statements
      """
      UPDATE retry_management SET created_at='2026-02-01T00:00:00Z',state='RESOLVED',due=null,updated_at='2026-02-01T00:02:00Z' WHERE service='Billing' AND grp='Invoices';
      UPDATE transactions SET status='SUCCESS' WHERE service='Billing' AND grp='Invoices';
      UPDATE retry_management SET created_at='2026-02-02T00:00:00Z' WHERE grp='Refunds';
      UPDATE retry_management SET created_at='2026-02-03T00:00:00Z',state='QUARANTINED' WHERE service='Orders';
      INSERT INTO retry_outbox(retry_management_id,revision,created_at,published_at)
      SELECT retry_management_id,n,created_at,created_at FROM retry_management CROSS JOIN generate_series(1,2) n WHERE service='Billing';
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome)
      SELECT execution_id,retry_management_id,revision,'http',created_at,created_at,
        CASE WHEN revision=1 THEN 'TIMEOUT' ELSE 'DELIVERED' END FROM retry_outbox;
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Header Accept = "application/json"


  Scenario: Count registrations once regardless of attempts and separate delivery from recovery
    Given ManagementService Http Request Url "/management/reports/recovery?from=2026-02-01&until=2026-02-03"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.totals.registered" = "2"
    Then I should get ManagementService Response body.jsonpath "$.totals.resolved" = "1"
    Then I should get ManagementService Response body.jsonpath "$.totals.outstanding" = "1"
    Then I should get ManagementService Response body.jsonpath "$.totals.exhausted" = "1"
    Then I should get ManagementService Response body.jsonpath "$.totals.meanRecoverySeconds" = "120"
    Then I should get ManagementService Response body.jsonpath "$.totals.attempts" = "4"
    Then I should get ManagementService Response body.jsonpath "$.totals.delivered" = "2"
    Then I should get ManagementService Response body.jsonpath "$.totals.unsuccessful" = "2"
    Then the recovery response excludes customer data

  Scenario: Filter a shared UUID by service and group and include quiet UTC days
    Given ManagementService Http Request Url "/management/reports/recovery?from=2026-02-01&until=2026-02-04&service=Orders&group=Invoices"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.totals.registered" = "1"
    Then I should get ManagementService Response body.jsonpath "$.totals.quarantined" = "1"
    Then I should get ManagementService Response body.jsonpath "$.days[0].date" = "2026-02-01"
    Then I should get ManagementService Response body.jsonpath "$.days[1].metrics.attempts" = "0"
    Then I should get ManagementService Response body.jsonpath "$.days[2].metrics.registered" = "1"

  Scenario: Include archived attempts and retries for older registrations
    Given the follow sql statements
      """
      UPDATE retry_management SET created_at='2026-01-31T23:00:00Z' WHERE state='RESOLVED';
      INSERT INTO archive_runs(origin,actor,cutoff) VALUES ('MANUAL','operator',now());
      INSERT INTO archive_entries SELECT retry_management_id,a.id,now() FROM retry_management r CROSS JOIN archive_runs a WHERE r.state='RESOLVED';
      INSERT INTO archived_outbox SELECT * FROM retry_outbox WHERE retry_management_id IN (SELECT retry_management_id FROM archive_entries);
      INSERT INTO archived_attempts SELECT * FROM retry_attempts WHERE execution_id IN (SELECT execution_id FROM archived_outbox);
      DELETE FROM retry_attempts WHERE execution_id IN (SELECT execution_id FROM archived_outbox);
      DELETE FROM retry_outbox WHERE execution_id IN (SELECT execution_id FROM archived_outbox);
      """
    Given ManagementService Http Request Url "/management/reports/recovery?from=2026-02-01&until=2026-02-02"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.totals.registered" = "0"
    Then I should get ManagementService Response body.jsonpath "$.days[0].metrics.attempts" = "2"

  Scenario Outline: Enforce read access and bounded UTC dates
    Given the API caller uses "<caller>" credentials
    Given ManagementService Http Request Url "/management/reports/recovery?from=<start>&until=<end>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <code>

    Examples:
      | caller   | start      | end        | code |
      | missing  | 2026-02-01 | 2026-02-02 | 401  |
      | sender   | 2026-02-01 | 2026-02-02 | 403  |
      | operator | 2026-02-30 | 2026-03-01 | 400  |
      | operator | 2026-02-01 | 2026-02-01 | 400  |
      | operator | 2026-02-01 | 2027-02-03 | 400  |
