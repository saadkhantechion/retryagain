Feature: Global Level 1 purge
  Background:
    Given a resolved invoice with a published execution and a completed callback
    And an archive is queued with a cutoff of 30 days ago
    And a committed archive batch before interruption
    And ManagementService Http Request Header Content-Type = "application/json; version=1.0"

  Scenario Outline: Preview by actual archive age without changing history
    Given the invoice was archived <days> days ago
    And ManagementService Http Request Method Get
    And ManagementService Http Request Url "/management/archives/purge/preview"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    And I should get ManagementService Response body.jsonpath "$.eligible" = "<count>"
    And archived_attempts table has one record
    And archive_runs table has one record
    Examples:
      | days | count |
      | 179  | 0     |
      | 180  | 1     |
      | 181  | 1     |

  Scenario: A confirmed manual purge invokes the real Lambda with scheduling off
    Given the invoice was archived 181 days ago
    And the archive Lambda is deployed in Floci
    And ManagementService Http Request Method Post
    And ManagementService Http Request Url "/management/archives/purge/runs"
    And the operator confirmed the current purge preview
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 202
    And only archived delivery history is purged

  Scenario: Enable independent weekly purging
    Given the invoice was archived 181 days ago
    And the archive Lambda is deployed in Floci
    And ManagementService Http Request Method Put
    And ManagementService Http Request Url "/management/archives/purge"
    And archive payload as
      """
      {"retentionDays":180,"enabled":true}
      """
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 200
    And the weekly purge targets the same Lambda
    And archived_attempts table has one record

  Scenario: Reject an unissued confirmation token
    Given the invoice was archived 181 days ago
    And ManagementService Http Request Method Post
    And ManagementService Http Request Url "/management/archives/purge/runs"
    And archive payload as
      """
      {"token":"forged","confirmation":"PURGE"}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    And archived_attempts table has one record

  Scenario: Scheduled purging runs through EventBridge and the same archive Lambda
    Given the invoice was archived 181 days ago
    And the archive Lambda is deployed in Floci
    And the follow sql statements
      """
      UPDATE purge_policy SET enabled=true;
      """
    When EventBridge dispatches the due purge
    Then only archived delivery history is purged

  Scenario: A standalone worker processes a due purge in an isolated scope
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      UPDATE purge_policy SET enabled=true,next_run=now();
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'OtherService','Invoices',1,30,callback_id,3,retry_interval FROM policies;
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT 'OtherService',grp,id,original,payload_is_json,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,1,3,'RESOLVED',4
      FROM policies WHERE service='OtherService';
      INSERT INTO archive_entries(retry_management_id,run_id)
      SELECT r.retry_management_id,j.id FROM retry_management r CROSS JOIN archive_runs j WHERE r.service='OtherService';
      """
    When the archive worker processes a batch of 10
    Then only archived delivery history is purged
    And archive_entries table has 2 records

  Scenario: Failing a purge batch rolls back the attempt deletion
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      UPDATE purge_policy SET enabled=true,next_run=now();
      CREATE FUNCTION reject_purge_test() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'blocked'; END; $$;
      CREATE TRIGGER reject_purge BEFORE DELETE ON archived_outbox FOR EACH ROW EXECUTE FUNCTION reject_purge_test();
      """
    When the archive worker processes a batch of 10
    Then archived_attempts table has one record
    And archived_outbox table has one record
    And the failed purge left its archive marker unchanged

  Scenario: A partial run resumes with its original cutoff and skips a previously marked entry
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      INSERT INTO archive_runs(operation,origin,actor,status,retention_days,cutoff,archived)
      VALUES ('PURGE','MANUAL','operator','RUNNING',180,now()-interval '180 days',1);
      DELETE FROM archived_attempts;
      DELETE FROM archived_outbox;
      UPDATE archive_entries SET purged_at=now(),purge_run_id=(select id from archive_runs where operation='PURGE');
      """
    When the archive worker processes a batch of 10
    Then the resumed purge leaves its counters unchanged

  Scenario: Recovery detail identifies purged attempts
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      INSERT INTO archive_runs(operation,origin,actor,status,retention_days,cutoff,archived,finished_at)
      VALUES ('PURGE','MANUAL','operator','COMPLETED',180,now()-interval '180 days',1,now());
      DELETE FROM archived_attempts;
      DELETE FROM archived_outbox;
      UPDATE archive_entries SET purged_at=now(),purge_run_id=(select id from archive_runs where operation='PURGE');
      """
    And ManagementService Http Request Method Get
    And ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    And I should get ManagementService Response body purgedAt is not null

  Scenario: Policy edits invalidate an earlier confirmation
    Given the invoice was archived 181 days ago
    And the operator confirmed the current purge preview
    And the follow sql statements
      """
      UPDATE purge_policy SET retention_days=30,revision=gen_random_uuid();
      """
    And ManagementService Http Request Method Post
    And ManagementService Http Request Url "/management/archives/purge/runs"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    And archived_attempts table has one record

  Scenario Outline: An unresolved retry never qualifies for permanent deletion
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      UPDATE retry_management SET state='<state>',attempts=retry_limit,expires_at=now();
      """
    And ManagementService Http Request Method Get
    And ManagementService Http Request Url "/management/archives/purge/preview"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    And I should get ManagementService Response body.jsonpath "$.eligible" = "0"
    And archived_attempts table has one record
    Examples:
      | state     |
      | EXPIRED   |
      | EXHAUSTED |
      | MANUAL    |

  Scenario: A transaction with no attempts receives a purge marker
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      DELETE FROM archived_attempts;
      DELETE FROM archived_outbox;
      UPDATE purge_policy SET enabled=true,next_run=now();
      """
    When the archive worker processes a batch of 10
    Then archive_entries table has one record
    And a zero-attempt archive has a completed purge marker

  Scenario: The worker skips an eligible archive when automatic purge is off
    Given the invoice was archived 181 days ago
    When the archive worker processes a batch of 10
    Then archived_attempts table has one record
    And archive_runs table has one record

  Scenario: Confirmation requires exact text even after a valid preview
    Given the invoice was archived 181 days ago
    And the operator confirmed the current purge preview
    And the operator cleared the confirmation text
    And ManagementService Http Request Method Post
    And ManagementService Http Request Url "/management/archives/purge/runs"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    And archived_attempts table has one record

  Scenario Outline: Reports retain only available attempts
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      UPDATE archived_attempts SET started_at='2026-02-01T01:00:00Z',completed_at='2026-02-01T01:01:00Z';
      DELETE FROM archived_attempts WHERE <removed>;
      DELETE FROM archived_outbox WHERE <removed>;
      """
    And ManagementService Http Request Method Get
    And ManagementService Http Request Url "/management/reports/recovery?from=2026-02-01&until=2026-02-03"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    And I should get ManagementService Response body.jsonpath "$.totals.attempts" = "<count>"
    Examples:
      | removed | count |
      | false   | 1     |
      | true    | 0     |

  Scenario: Concurrent deliveries of one scheduled purge commit only once
    Given the invoice was archived 181 days ago
    And the weekly purge is enabled for EventBridge
    When two workers receive the same purge occurrence concurrently
    Then only archived delivery history is purged
    And exactly one scheduled purge was recorded

  Scenario: Replaying a completed occurrence cannot purge newly eligible history
    Given the invoice was archived 181 days ago
    And the weekly purge is enabled for EventBridge
    And the follow sql statements
      """
      INSERT INTO archive_runs(id,operation,origin,actor,status,retention_days,cutoff,finished_at)
      VALUES ('6a897bc5-156d-4406-b4aa-5a04239f739e','PURGE','SCHEDULED','operator','COMPLETED',180,now()-interval '182 days',now()-interval '2 days');
      """
    When the scheduled purge occurrence arrives
    Then exactly one scheduled purge was recorded
    And archived_attempts table has one record
    And archived_outbox table has one record

  Scenario: A scheduled purge cannot take over a running archive
    Given the weekly purge is enabled for EventBridge
    And the follow sql statements
      """
      UPDATE archive_entries SET archived_at=now()-interval '181 days';
      """
    When the scheduled purge occurrence arrives
    Then the original archive is still the only active job
    And archived_attempts table has one record
    And archived_outbox table has one record

  Scenario: A publication added after archiving prevents deletion
    Given the invoice was archived 181 days ago
    And the weekly purge is enabled for EventBridge
    And the follow sql statements
      """
      INSERT INTO retry_outbox(retry_management_id,revision,created_at)
      SELECT retry_management_id,4,now() FROM retry_management;
      """
    When the scheduled purge occurrence arrives
    Then exactly one scheduled purge was recorded
    And archived_attempts table has one record
    And archived_outbox table has one record

  Scenario: An incomplete callback after archiving prevents deletion
    Given the invoice was archived 181 days ago
    And the weekly purge is enabled for EventBridge
    And the follow sql statements
      """
      INSERT INTO retry_outbox(retry_management_id,revision,created_at,published_at)
      SELECT retry_management_id,4,now(),now() FROM retry_management;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,outcome)
      SELECT execution_id,retry_management_id,2,'http',now(),'STARTED' FROM retry_outbox;
      """
    When the scheduled purge occurrence arrives
    Then exactly one scheduled purge was recorded
    And archived_attempts table has one record
    And archived_outbox table has one record

  Scenario: A later archive run cannot rearchive a purged invoice
    Given the invoice was archived 181 days ago
    And the follow sql statements
      """
      INSERT INTO archive_runs(operation,origin,actor,status,retention_days,cutoff,archived,attempts,publications,finished_at)
      VALUES ('PURGE','MANUAL','operator','COMPLETED',180,now()-interval '180 days',1,1,1,now());
      DELETE FROM archived_attempts;
      DELETE FROM archived_outbox;
      UPDATE archive_entries SET purged_at=now(),purge_run_id=(select id from archive_runs where operation='PURGE');
      """
    And an archive is queued with a cutoff of 30 days ago
    When the archive worker processes a batch of 10
    Then only archived delivery history is purged
    And archive_entries table has one record
    And the subsequent archive completed without moving any history
