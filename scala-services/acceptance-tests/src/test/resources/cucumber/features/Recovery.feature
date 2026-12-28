Feature: Business acknowledgment and recovery

  Background:
    Given the follow sql statements
      """
      INSERT INTO schedulers (id,name,running) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing',true);
      INSERT INTO callbacks (id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','BillingCallback','{"http":{"url":"https://billing.example.com"}}');
      INSERT INTO policies (service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,scheduler_id)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,
              '{"fixed":{"intervalSeconds":30}}','ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,
              '{"contractVersion":"1.0","transactionServiceName":"BillingService","transactionGroupName":"Invoices","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionTimestamp":"2026-01-01T09:00:00Z","transactionStatus":"FAILED"}','2026-01-01T09:00:00Z','FAILED');
      UPDATE policies SET policy_uuid='55afeca8-2d67-4174-939a-05bafee61cf5',version=2;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,1,retry_count,'QUEUED',3 FROM policies;
      INSERT INTO retry_outbox(execution_id,retry_management_id,revision,created_at)
      SELECT 'cd822836-7745-4ce2-b005-667f5b2721ee',retry_management_id,revision,now() FROM retry_management;
      UPDATE retry_management SET interval_snapshot=p.retry_interval,callback_snapshot=c.endpoint
      FROM policies p JOIN callbacks c ON p.callback_id=c.id;
      UPDATE retry_outbox SET published_at=now();
      """
    Given transaction payload as
      """
      {
        "contractVersion":"1.0",
        "transactionServiceName":"BillingService",
        "transactionGroupName":"Invoices",
        "transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionTimestamp":"2026-01-01T09:01:00Z",
        "transactionStatus":"SUCCESS"
      }
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    Given ReceiverService Http Request Header Accept = "text/plain"

  Scenario: The application reports success before the published reference is consumed
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Response body = "RESOLVED"
    Then retry_management table column "revision" = "4"
    Then retry_attempts table has 0 records
    Then retry_management table column "attempts" = "0"

  Scenario: The callback reports success through the receiver before returning HTTP 200
    When 1 executor receives the reference with "success during delivery"
    Then the callback was invoked 1 time
    Then I should get ReceiverService Http Response StatusCode = 200
    Then I should get ReceiverService Response body = "RESOLVED"
    Then Transaction table column "status" = "SUCCESS"
    Then retry_management table column "state" = "RESOLVED"
    Then retry_management table column "due" = "null"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "lease_owner" = "null"
    Then retry_attempts table column "outcome" = "DELIVERED"
    Then retry_attempts table column "http_status" = "200"

  Scenario Outline: A fresh receiver resolves an exhausted transaction after <outcome>
    Given the follow sql statements
      """
      UPDATE retry_management SET attempts=1,retry_limit=1,state='EXHAUSTED',revision=4;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
      SELECT execution_id,retry_management_id,1,'http',now(),now(),'<outcome>',<status> FROM retry_outbox;
      """
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Response body = "RESOLVED"
    Then retry_management table column "state" = "RESOLVED"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "revision" = "5"
    Then retry_attempts table column "outcome" = "<outcome>"

    Examples:
      | outcome   | status |
      | DELIVERED | 200    |
      | TIMEOUT   | null   |

  Scenario: Replaying an execution after success preserves the original history
    Given the follow sql statements
      """
      UPDATE transactions SET status='SUCCESS';
      UPDATE retry_management SET state='RESOLVED',revision=4;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
      SELECT execution_id,retry_management_id,1,'http',now(),now(),'DELIVERED',200 FROM retry_outbox;
      """
    When 1 executor receives the reference with "HTTP 200"
    Then the callback was invoked 0 times
    Then retry_attempts table has one record
    Then retry_attempts table column "outcome" = "DELIVERED"
    Then retry_management table column "state" = "RESOLVED"
    Then retry_management table column "revision" = "4"

  Scenario: Replaying the original failure after success cannot schedule another attempt
    Given the follow sql statements
      """
      UPDATE transactions SET status='SUCCESS';
      UPDATE retry_management SET state='RESOLVED',revision=4;
      """
    Given transaction payload as
      """
      {
        "contractVersion":"1.0",
        "transactionServiceName":"BillingService",
        "transactionGroupName":"Invoices",
        "transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionTimestamp":"2026-01-01T09:00:00Z",
        "transactionStatus":"FAILED",
        "transactionPayload":"opaque"
      }
      """
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 200
    Then I should get ReceiverService Response body = "RESOLVED"
    Then Transaction table column "status" = "SUCCESS"
    Then retry_management table column "revision" = "4"
    Then retry_management table column "due" = "null"
    Then retry_outbox table has one record
