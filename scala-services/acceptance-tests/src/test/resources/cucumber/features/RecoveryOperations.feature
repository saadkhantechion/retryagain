Feature: Operator recovery actions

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
      UPDATE transactions SET original_context=original_context || '{"transactionCorrelationId":"trace-42"}';
      UPDATE retry_management SET attempts=1,retry_limit=1,state='EXHAUSTED',revision=4;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
      SELECT execution_id,retry_management_id,1,'http',now(),now(),'FAILED',503 FROM retry_outbox;
      """
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"

  Scenario: Inspect a transaction and its attempt history
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.transaction.state" = "EXHAUSTED"
    Then I should get ManagementService Response body.jsonpath "$.transaction.revision" = "4"
    Then I should get ManagementService Response body.jsonpath "$.transaction.correlationId" = "trace-42"
    Then I should get ManagementService Response body.jsonpath "$.history.length()" = "1"
    Then I should get ManagementService Response body.jsonpath "$.history[0].outcome" = "FAILED"
    Then I should get ManagementService Response body.jsonpath "$.history[0].httpStatus" = "503"
    Then I should get ManagementService Response body.jsonpath "$.history[0].attemptNumber" = "1"
    Then the recovery response excludes customer data

  Scenario: An operator inspects the original text payload
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311?includePayload=true"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.transactionPayload" = "opaque"
    Then I should get ManagementService Response body.jsonpath "$.payloadIsJson" = "false"

  Scenario: A viewer cannot retrieve customer data even when requesting the payload
    Given the follow sql statements
      """
      INSERT INTO app_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311?includePayload=true"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then the recovery response excludes customer data

  Scenario: An operator can still inspect history after payload retention
    Given the follow sql statements
      """
      UPDATE transactions SET status='SUCCESS',original=null,redacted_at=now();
      UPDATE retry_management SET state='RESOLVED',due=null;
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311?includePayload=true"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then the recovery response excludes customer data
    Then I should get ManagementService Response body.jsonpath "$.history.length()" = "1"

  Scenario: Search by exact correlation ID only within the requested service and group
    Given the follow sql statements
      """
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT service,'Refunds',version,delay_seconds,callback_id,retry_count,retry_interval FROM policies;
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,'Refunds',id,original,payload_is_json,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,3,'QUEUED',7 FROM policies WHERE grp='Refunds';
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions?correlationId=trace-42"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.transactions.length()" = "1"
    Then I should get ManagementService Response body.jsonpath "$.transactions[0].state" = "EXHAUSTED"
    Then the recovery response excludes customer data

  Scenario: No partial correlation matches
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions?correlationId=trace"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.transactions.length()" = "0"

  Scenario: Reject a UUID in another service
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/Other/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404

  Scenario: A replay grants exactly one additional attempt and records the authenticated operator
    Given ManagementService Http Request Header X-Actor = "impersonator"
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/replay"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "retry_limit" = "2"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "revision" = "5"
    Then retry_attempts table has one record
    Then retry_outbox table has one record
    Then recovery_audit table has one record
    Then recovery_audit table column "actor" = "test-user"
    Then recovery_audit table column "reason" = "Repair confirmed"
    Then recovery_audit table column "action" = "REPLAY"
    Then recovery_audit table column "revision" = "5"
    Then recovery_audit table column "id" = "459d4063-fbae-41d5-96cf-9b70aa90f311"

  Scenario Outline: Reject replay of <case> work
    Given the follow sql statements
      """
      <setup>
      """
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/replay"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then retry_management table column "state" = "<state>"
    Then retry_management table column "retry_limit" = "1"
    Then recovery_audit table has 0 records

    Examples:
      | case            | setup                                                                                  | state     |
      | resolved        | UPDATE transactions SET status='SUCCESS'; UPDATE retry_management SET state='RESOLVED';| RESOLVED  |
      | expired         | UPDATE retry_management SET state='EXPIRED',expires_at=now();                          | EXPIRED   |
      | past deadline   | UPDATE retry_management SET expires_at=now();                                          | EXHAUSTED |
      | stale snapshot  | UPDATE retry_management SET revision=6;                                                | EXHAUSTED |
      | paused          | UPDATE policies SET paused=true;                                                       | EXHAUSTED |
      | queued          | UPDATE retry_management SET state='QUEUED',attempts=0;                                 | QUEUED    |
      | pending         | UPDATE retry_management SET state='PENDING',attempts=0,due=now();                      | PENDING   |

  Scenario: Pause invalidates a published reference without consuming an attempt
    Given the follow sql statements
      """
      UPDATE retry_management SET state='QUEUED',revision=3,attempts=0;
      """
    Given recovery payload as
      """
      {"reason":"Billing outage"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/pause"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then Policy table column "paused" = "true"
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "revision" = "4"
    Then retry_management table column "attempts" = "0"
    Then recovery_audit table column "action" = "PAUSE"

  Scenario: Resume makes a paused group available to its scheduler
    Given the follow sql statements
      """
      UPDATE policies SET paused=true;
      """
    Given recovery payload as
      """
      {"reason":"Restored"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/resume"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then Policy table column "paused" = "false"
    Then recovery_audit table column "action" = "RESUME"

  Scenario: Do not accept an empty reason
    Given recovery payload as
      """
      {"reason":"  "}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/pause"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then Policy table column "paused" = "false"
    Then recovery_audit table has 0 records

  Scenario: Sender credentials cannot schedule manual delivery
    Given the API caller uses "sender" credentials
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/replay"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
    Then retry_management table column "state" = "EXHAUSTED"
    Then recovery_audit table has 0 records

  Scenario: Inspect only the requested group's audit records with the latest action first
    Given the follow sql statements
      """
      INSERT INTO recovery_audit(service,grp,action,reason,actor) VALUES
      ('BillingService','Invoices','PAUSE','Investigating','operator-a'),
      ('BillingService','Invoices','RESUME','Restored','operator-b'),
      ('Other','Invoices','PAUSE','Unrelated','operator-c');
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/audit"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.entries.length()" = "2"
    Then I should get ManagementService Response body.jsonpath "$.entries[0].action" = "RESUME"
    Then I should get ManagementService Response body.jsonpath "$.entries[0].actor" = "operator-b"
    Then I should get ManagementService Response body.jsonpath "$.entries[1].reason" = "Investigating"

  Scenario Outline: Only an unpaused group can queue a manually granted attempt
    Given the follow sql statements
      """
      UPDATE policies SET paused=<paused>;
      UPDATE retry_management SET state='PENDING',retry_limit=2,revision=5,due='2026-01-01T10:00:00Z';
      """
    When 1 scheduler worker poll at "2026-01-01T10:00:00Z" with batch size 1
    Then retry_management table column "state" = "<state>"
    Then retry_outbox table has <count> records

    Examples:
      | paused | state   | count |
      | true   | PENDING | 1     |
      | false  | QUEUED  | 2     |

  Scenario: Two operators cannot grant the same revision two additional attempts
    Given recovery payload as
      """
      {"reason":"Service repaired","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/replay"
    When two operators concurrently invoke the same ManagementService request
    Then the two operators receive status codes 202 and 409
    Then retry_management table column "retry_limit" = "2"
    Then retry_management table column "revision" = "5"
    Then recovery_audit table has one record

  Scenario: The sender cannot read operator history
    Given the API caller uses "sender" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/audit"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario: A pause preserves an execution already in flight
    Given the follow sql statements
      """
      UPDATE retry_management SET state='EXECUTING',attempts=0,lease_owner='worker',lease_until=now()+interval '1 minute';
      """
    Given recovery payload as
      """
      {"reason":"Investigating downstream incident"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/pause"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then retry_management table column "state" = "EXECUTING"
    Then retry_management table column "lease_owner" = "worker"
    Then retry_management table column "revision" = "4"
    Then Policy table column "paused" = "true"

  Scenario: Reject a repeated pause without creating another audit entry
    Given the follow sql statements
      """
      UPDATE policies SET paused=true;
      """
    Given recovery payload as
      """
      {"reason":"Investigating downstream incident"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/pause"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then recovery_audit table has 0 records

  Scenario: Release one manual retry without extending its limit
    Given the follow sql statements
      """
      UPDATE retry_management SET state='MANUAL',interval_snapshot='{"manual":{}}',retry_limit=3;
      """
    Given recovery payload as
      """
      {"reason":"Release approved","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/replay"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "retry_limit" = "3"
    Then retry_management table column "attempts" = "1"
    Then recovery_audit table column "reason" = "Release approved"

  Scenario Outline: Deny <reason> release of a manual retry
    Given the follow sql statements
      """
      UPDATE retry_management SET state='MANUAL',retry_limit=3,interval_snapshot='{"manual":{}}';
      <setup>
      """
    Given recovery payload as
      """
      {"reason":"Release approved","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/replay"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then recovery_audit table has 0 records
    Then retry_management table column "retry_limit" = "3"

    Examples:
      | reason   | setup                                                       |
      | expired  | UPDATE retry_management SET expires_at=now();               |
      | paused   | UPDATE policies SET paused=true;                            |
      | stale    | UPDATE retry_management SET revision=5;                     |
      | repeated | UPDATE retry_management SET state='PENDING',due=now();      |
