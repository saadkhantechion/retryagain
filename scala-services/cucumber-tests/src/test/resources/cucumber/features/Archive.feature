Feature: Process archive batches in PostgreSQL

  Background:
    Given a resolved invoice with a published execution and a completed callback

  Scenario: A queued run moves the eligible history and preserves the original transaction
    Given an archive is queued with a cutoff of 30 days ago
    When the archive worker processes a batch of 10
    Then archive_runs table column "status" = "COMPLETED"
    Then archive_runs table column "origin" = "MANUAL"
    Then archive_runs table column "archived" = "1"
    Then archive_runs table column "attempts" = "1"
    Then archive_runs table column "publications" = "1"
    Then archive_entries table has one record
    Then archived_attempts table column "http_status" = "200"
    Then archived_outbox table has one record
    Then retry_attempts table has 0 records
    Then retry_outbox table has 0 records
    Then Transaction table column "status" = "SUCCESS"
    Then Transaction table column "id" = "459d4063-fbae-41d5-96cf-9b70aa90f311"
    Then retry_management table column "state" = "RESOLVED"

  Scenario: A full batch stops at its limit and leaves the remaining work for the next poll
    Given an archive is queued with a cutoff of 30 days ago
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,payload_is_json,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,updated_at)
      SELECT service,grp,id,policy_id,version,3,'RESOLVED',now()-interval '35 days' FROM transactions JOIN policies USING(service,grp)
      WHERE id <> '459d4063-fbae-41d5-96cf-9b70aa90f311';
      """
    When the archive worker processes a batch of 1
    Then archive_runs table column "status" = "RUNNING"
    Then archive_runs table column "finished_at" = "null"
    Then archive_runs table column "archived" = "1"
    Then archive_entries table has one record
    Then archived_attempts table has one record
    Then archived_outbox table has one record
    Then retry_management table has 2 records

  Scenario: No scheduled or queued work leaves eligible history untouched
    When the archive worker processes a batch of 10
    Then archive_runs table has 0 records
    Then archive_entries table has 0 records
    Then retry_attempts table has one record
    Then retry_outbox table has one record

  Scenario: Two workers process one overdue occurrence and preserve the successful identity
    Given the follow sql statements
      """
      INSERT INTO archive_schedule(age_days,every_hours,actor,next_run) VALUES(30,24,'operator',now()-interval '2 days');
      """
    When two archive workers process the same job
    Then archive_runs table has one record
    Then archive_runs table column "status" = "COMPLETED"
    Then archive_runs table column "origin" = "SCHEDULED"
    Then archive_runs table column "actor" = "operator"
    Then the archive schedule advances one interval from the scheduled run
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
    Then archive_schedule table has one record
    Then archive_entries table has 0 records
    Then retry_attempts table has one record
    Then retry_outbox table has one record

  Scenario Outline: Exclude <reason>
    Given an archive is queued with a cutoff of 30 days ago
    Given the follow sql statements
      """
      <change>
      """
    When the archive worker processes a batch of 10
    Then archive_runs table column "status" = "COMPLETED"
    Then archive_runs table column "attempts" = "0"
    Then archive_runs table column "publications" = "0"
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
    Then archive_runs table column "attempts" = "1"
    Then archive_runs table column "publications" = "1"
    Then the original archive cutoff is preserved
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
    Then archive_runs table column "failure" = "Batch rolled back. Retry the archive after checking storage."
    Then archive_runs table column "archived" = "0"
    Then archived_attempts table has 0 records
    Then archive_entries table has 0 records
    Then archived_outbox table has 0 records
    Then retry_attempts table has one record
    Then retry_outbox table has one record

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
    Then the failed and completed archive runs each own one entry
    Then archive_entries table has 2 records
    Then archived_attempts table has one record
    Then archived_outbox table has one record
