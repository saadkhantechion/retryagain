Feature: Management dashboard API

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
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Header Accept = "application/json"

  Scenario: Inspect exhausted transactions while retaining backlog totals
    Given ManagementService Http Request Url "/management/dashboard?state=EXHAUSTED"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.backlog" = "2"
    Then I should get ManagementService Response body.jsonpath "$.exhausted" = "1"
    Then I should get ManagementService Response body.jsonpath "$.total" = "1"
    Then I should get ManagementService Response body.jsonpath "$.rows[0].group" = "Refunds"
    Then I should get ManagementService Response body.jsonpath "$.rows[0].transaction.attempts" = "3"
    Then the recovery response excludes customer data

  Scenario Outline: Find a paused retry by <key> in its own service and group
    Given ManagementService Http Request Url "/management/dashboard?service=Billing&group=Invoices&search=<key>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.total" = "1"
    Then I should get ManagementService Response body.jsonpath "$.rows[0].service" = "Billing"
    Then I should get ManagementService Response body.jsonpath "$.rows[0].transaction.paused" = "true"
    Then I should get ManagementService Response body.jsonpath "$.rows[0].transaction.state" = "PENDING"

    Examples:
      | key                                  |
      | trace-42                             |
      | 459D4063-FBAE-41D5-96CF-9B70AA90F311 |

  Scenario: Page through the active backlog
    Given ManagementService Http Request Url "/management/dashboard?state=BACKLOG&offset=1"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Response body.jsonpath "$.total" = "2"
    Then I should get ManagementService Response body.jsonpath "$.rows.length()" = "1"

  Scenario: Display the paused status in the policy editor
    Given ManagementService Http Request Url "/management/policies"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Response body.jsonpath "$.policies[0].paused" = "true"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].paused" = "false"

  Scenario Outline: Deny invalid or unauthorized dashboard queries
    Given the API caller uses "<caller>" credentials
    Given ManagementService Http Request Url "/management/dashboard?state=<state>&offset=<offset>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <code>

    Examples:
      | caller   | state   | offset | code |
      | missing  | BACKLOG | 0      | 401  |
      | sender   | BACKLOG | 0      | 403  |
      | operator | UNKNOWN | 0      | 400  |
      | operator | PENDING | -1     | 400  |

  Scenario: Count current queue and exhaustion without reporting paused work as late
    Given ManagementService Http Request Url "/management/metrics"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.overdue" = "0"
    Then I should get ManagementService Response body.jsonpath "$.oldestDueLagSeconds" = "0"
    Then I should get ManagementService Response body.jsonpath "$.queued" = "1"
    Then I should get ManagementService Response body.jsonpath "$.callbackFailuresLast5m" = "0"
    Then I should get ManagementService Response body.jsonpath "$.exhausted" = "1"

  Scenario: Count recent failed callbacks and exclude older failures and deliveries
    Given the follow sql statements
      """
      INSERT INTO retry_outbox(retry_management_id,revision,created_at)
      SELECT r.retry_management_id,n,now() FROM retry_management r CROSS JOIN generate_series(1,4) n WHERE grp='Refunds';
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome)
      SELECT execution_id,retry_management_id,revision,'http',now()-interval '10 minutes',
        CASE WHEN revision=4 THEN now()-interval '6 minutes' ELSE now() END,
        CASE revision WHEN 1 THEN 'TIMEOUT' WHEN 2 THEN 'DELIVERED' ELSE 'FAILED' END FROM retry_outbox;
      """
    Given ManagementService Http Request Url "/management/metrics"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.callbackFailuresLast5m" = "2"
