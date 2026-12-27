Feature: Archive resolved retry history in the current tenant

  Background:
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Billing','{"http":{"url":"https://example.org"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'{"fixed":{"intervalSeconds":30}}');
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,
        '{"contractVersion":"1.0"}','2020-01-01T00:00:00Z','SUCCESS');
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision,updated_at)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,3,'RESOLVED',4,
        now()-interval '40 days' FROM policies;
      INSERT INTO retry_outbox(retry_management_id,revision,created_at,published_at)
      SELECT retry_management_id,3,updated_at,updated_at FROM retry_management;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
      SELECT execution_id,retry_management_id,1,'http',created_at,published_at,'DELIVERED',200 FROM retry_outbox;
      """

  Scenario: Preview without changing history
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/archives/preview?ageDays=30"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.eligible" = "1"
    Then archive_runs table has 0 records
    Then retry_attempts table has one record

  Scenario: A manual run is accepted for background processing
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/runs"
    Given archive payload as
      """
      {"ageDays":30}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then I should get ManagementService Response body.jsonpath "$.status" = "QUEUED"
    Then archive_runs table column "origin" = "MANUAL"
    Then archive_entries table has 0 records

  Scenario: Concurrent operators cannot enqueue overlapping jobs
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/runs"
    Given archive payload as
      """
      {"ageDays":30}
      """
    When two operators concurrently invoke the same ManagementService request
    Then the two operators receive status codes 202 and 409
    Then archive_runs table has one record

  Scenario: A sender cannot archive a tenant
    Given the API caller uses "sender" credentials
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/runs"
    Given archive payload as
      """
      {"ageDays":30}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
    Then archive_runs table has 0 records

  Scenario Outline: Enforce the age and recurrence bounds
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/archives/schedule"
    Given archive payload as
      """
      {"ageDays":<days>,"everyHours":<hours>}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then archive_schedule table has 0 records

    Examples:
      | days  | hours |
      | 0     | 24    |
      | 36501 | 1     |
      | 1     | 0     |
      | 1     | 8761  |

  Scenario: Create a daily schedule
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/archives/schedule"
    Given archive payload as
      """
      {"ageDays":30,"everyHours":24}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body nextRun is not null
    Then archive_schedule table column "every_hours" = "24"

  Scenario: Disabling a schedule leaves a queued run intact
    Given an archive is queued with a cutoff of 30 days ago
    Given the follow sql statements
      """
      INSERT INTO archive_schedule(age_days,every_hours,actor,next_run) VALUES(30,24,'operator',now());
      """
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/archives/schedule"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then archive_schedule table has 0 records
    Then archive_runs table column "status" = "QUEUED"

  Scenario: Two workers process one overdue occurrence and preserve the successful identity
    Given the follow sql statements
      """
      INSERT INTO archive_schedule(age_days,every_hours,actor,next_run) VALUES(30,24,'operator',now()-interval '2 days');
      """
    When two archive workers process the same tenant
    Then archive_runs table has one record
    Then archive_runs table column "status" = "COMPLETED"
    Then archive_runs table column "origin" = "SCHEDULED"
    Then archive_runs table column "archived" = "1"
    Then archive_runs table column "attempts" = "1"
    Then archive_runs table column "publications" = "1"
    Then archive_entries table has one record
    Then archived_outbox table has one record
    Then archived_attempts table column "outcome" = "DELIVERED"
    Then retry_outbox table has 0 records
    Then retry_attempts table has 0 records
    Then Transaction table column "original" = "opaque"
    Then Transaction table column "status" = "SUCCESS"
    Then retry_management table column "state" = "RESOLVED"

  Scenario: A future schedule stays idle
    Given the follow sql statements
      """
      INSERT INTO archive_schedule(age_days,every_hours,actor,next_run) VALUES(30,24,'operator',now()+interval '1 day');
      """
    When the archive worker processes a batch of 10
    Then archive_runs table has 0 records

  Scenario Outline: Exclude <reason>
    Given an archive is queued with a cutoff of 30 days ago
    Given the follow sql statements
      """
      <change>
      """
    When the archive worker processes a batch of 10
    Then archive_runs table column "archived" = "0"
    Then archive_entries table has 0 records
    Then retry_outbox table has one record
    Then retry_attempts table has one record

    Examples:
      | reason                | change                                                                       |
      | recently resolved     | UPDATE retry_management SET updated_at=now()                                  |
      | unfinished callback   | UPDATE retry_attempts SET outcome='STARTED',completed_at=null                 |
      | unpublished execution | UPDATE retry_outbox SET published_at=null                                     |
      | live retry            | UPDATE retry_management SET state='PENDING',due=now()                         |
      | failed transaction    | UPDATE transactions SET status='FAILED'                                       |
      | exhausted retry       | UPDATE retry_management SET state='EXHAUSTED',attempts=retry_limit             |
      | expired retry         | UPDATE retry_management SET state='EXPIRED',expires_at=now()                   |

  Scenario: Resume a committed batch without duplicating records or advancing the cutoff
    Given an archive is queued with a cutoff of 30 days ago
    Given a committed archive batch before interruption
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,payload_is_json,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,updated_at)
      SELECT service,grp,id,policy_id,version,3,'RESOLVED',now()-interval '29 days' FROM transactions JOIN policies USING(service,grp)
      WHERE id <> '459d4063-fbae-41d5-96cf-9b70aa90f311';
      """
    When the archive worker processes a batch of 10
    Then archive_runs table column "status" = "COMPLETED"
    Then archive_runs table column "archived" = "1"
    Then archived_attempts table has one record
    Then archive_entries table has one record

  Scenario: Failure after copying history rolls back every change in the batch
    Given an archive is queued with a cutoff of 30 days ago
    Given the follow sql statements
      """
      UPDATE archive_runs SET attempts=9223372036854775807;
      """
    When the archive worker processes a batch of 10
    Then archive_runs table column "status" = "FAILED"
    Then archive_entries table has 0 records
    Then archived_outbox table has 0 records
    Then retry_attempts table has one record
    Then retry_outbox table has one record

  Scenario: Recovery detail still reads archived attempts
    Given an archive is queued with a cutoff of 30 days ago
    Given a committed archive batch before interruption
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.history[0].outcome" = "DELIVERED"
    Then the recovery response excludes customer data

  @isolation
  Scenario: A queued job cannot move history in another tenant
    Given the current tenant is "globex"
    Given an archive is queued with a cutoff of 30 days ago
    When the shared archive worker polls active tenants
    Then tenant "globex" has archive_runs column "archived" equal to "0"
    Then tenant "default" has 1 records in retry_attempts
    Then tenant "default" has 0 records in archive_entries

  Scenario: View the saved schedule and the last outcome without exposing the payload
    Given the follow sql statements
      """
      INSERT INTO archive_schedule(age_days,every_hours,actor,next_run) VALUES(45,12,'operator',now()+interval '1 hour');
      INSERT INTO archive_runs(origin,actor,cutoff,status,archived,attempts,publications,finished_at)
      VALUES('MANUAL','operator',now()-interval '90 days','COMPLETED',5,7,8,now());
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/archives"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.schedule.everyHours" = "12"
    Then I should get ManagementService Response body.jsonpath "$.schedule.ageDays" = "45"
    Then I should get ManagementService Response body.jsonpath "$.runs[0].status" = "COMPLETED"
    Then I should get ManagementService Response body.jsonpath "$.runs[0].archived" = "5"
    Then I should get ManagementService Response body.jsonpath "$.runs[0].attempts" = "7"
    Then I should get ManagementService Response body.jsonpath "$.runs[0].publications" = "8"
    Then the recovery response excludes customer data

  Scenario: Changing a recurring schedule replaces its previous settings
    Given the follow sql statements
      """
      INSERT INTO archive_schedule(age_days,every_hours,actor,next_run) VALUES(30,24,'operator',now());
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/archives/schedule"
    Given archive payload as
      """
      {"ageDays":60,"everyHours":48}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then archive_schedule table has one record
    Then archive_schedule table column "age_days" = "60"
    Then archive_schedule table column "every_hours" = "48"

  Scenario: Archive exactly at the resolution cutoff
    Given the follow sql statements
      """
      INSERT INTO archive_runs(origin,actor,cutoff) SELECT 'MANUAL','operator',updated_at FROM retry_management;
      """
    When the archive worker processes a batch of 5
    Then archive_runs table column "archived" = "1"
    Then archive_entries table has one record

  Scenario: A new run after failure skips already committed transactions
    Given an archive is queued with a cutoff of 30 days ago
    Given a committed archive batch before interruption
    Given the follow sql statements
      """
      UPDATE archive_runs SET status='FAILED',finished_at=now(),failure='interrupted next batch';
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,payload_is_json,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,updated_at)
      SELECT service,grp,id,policy_id,version,3,'RESOLVED',now()-interval '50 days' FROM transactions JOIN policies USING(service,grp)
      WHERE id <> '459d4063-fbae-41d5-96cf-9b70aa90f311';
      """
    Given an archive is queued with a cutoff of 30 days ago
    When the archive worker processes a batch of 10
    Then archive_runs table has 2 records
    Then archive_entries table has 2 records
    Then archived_attempts table has one record
    Then archived_outbox table has one record

  Scenario: Payload redaction still works after retry history is archived
    Given an archive is queued with a cutoff of 30 days ago
    Given a committed archive batch before interruption
    When retention processes resolved transactions through "2099-01-01T00:00:00Z"
    Then retention redacted 1 transaction
    Then Transaction table column "original" = "null"
    Then archive_entries table has one record
    Then archived_attempts table column "http_status" = "200"

  @isolation
  Scenario: Archive status only shows the requesting tenant
    Given an archive is queued with a cutoff of 30 days ago
    Given the current tenant is "acme"
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/archives"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.runs.length()" = "0"
    Then tenant "default" has 1 records in archive_runs
