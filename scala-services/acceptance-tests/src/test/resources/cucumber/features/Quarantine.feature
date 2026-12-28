Feature: Quarantine and manual intervention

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

  Scenario Outline: <command> on <initial> preserves history and the retry budget
    Given the follow sql statements
      """
      UPDATE retry_management SET state='<initial>',retry_limit=<budget>,expires_at=<deadline>,due=case when '<initial>'='PENDING' then now() end;
      """
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/<command>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then retry_management table column "state" = "<result>"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "retry_limit" = "<budget>"
    Then retry_management table column "revision" = "5"
    Then retry_attempts table has one record
    Then recovery_audit table has one record
    Then recovery_audit table column "actor" = "test-user"
    Then recovery_audit table column "reason" = "Repair confirmed"
    Then recovery_audit table column "action" = "<audit>"
    Then recovery_audit table column "revision" = "5"

    Examples:
      | command         | initial     | budget | deadline | result      | audit           |
      | quarantine      | PENDING     | 3      | null     | QUARANTINED | QUARANTINE      |
      | quarantine      | QUEUED      | 3      | null     | QUARANTINED | QUARANTINE      |
      | quarantine      | MANUAL      | 3      | null     | QUARANTINED | QUARANTINE      |
      | quarantine      | EXHAUSTED   | 1      | null     | QUARANTINED | QUARANTINE      |
      | release         | QUARANTINED | 3      | null     | PENDING     | RELEASE         |
      | release         | QUARANTINED | 1      | null     | EXHAUSTED   | RELEASE         |
      | override-expiry | EXPIRED     | 3      | now()    | MANUAL      | OVERRIDE_EXPIRY |
      | override-expiry | EXPIRED     | 1      | now()    | EXHAUSTED   | OVERRIDE_EXPIRY |
      | override-expiry | QUARANTINED | 3      | now()    | QUARANTINED | OVERRIDE_EXPIRY |

  Scenario Outline: Reject <command> when <condition>
    Given the follow sql statements
      """
      UPDATE retry_management SET state='QUARANTINED',retry_limit=3;
      <setup>
      """
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/<command>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then recovery_audit table has 0 records

    Examples:
      | command         | condition         | setup                                                                             |
      | replay          | held              | UPDATE retry_management SET revision=4;                                           |
      | release         | stale             | UPDATE retry_management SET revision=5;                                           |
      | release         | expired           | UPDATE retry_management SET expires_at=now();                                     |
      | release         | paused            | UPDATE policies SET paused=true;                                                  |
      | override-expiry | still valid       | UPDATE retry_management SET expires_at=now()+interval '1 hour';                  |
      | quarantine      | running           | UPDATE retry_management SET state='EXECUTING',lease_owner='a',lease_until=now(); |
      | quarantine      | resolved          | UPDATE transactions SET status='SUCCESS'; UPDATE retry_management SET state='RESOLVED'; |

  Scenario: Only one operator can quarantine the same revision
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/quarantine"
    When two operators concurrently invoke the same ManagementService request
    Then the two operators receive status codes 202 and 409
    Then recovery_audit table has one record

  Scenario: Viewers cannot quarantine a failure
    Given the follow sql statements
      """
      INSERT INTO app_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/quarantine"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
    Then recovery_audit table has 0 records

  Scenario: An override on elapsed queued work establishes a finite new deadline
    Given the follow sql statements
      """
      UPDATE retry_management SET state='QUEUED',retry_limit=3,expires_at=now()-interval '1 day';
      """
    Given recovery payload as
      """
      {"reason":"Repair confirmed","expectedRevision":4}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311/override-expiry"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then the expiry is exactly 24 hours after the intervention
    Then retry_management table column "state" = "MANUAL"
