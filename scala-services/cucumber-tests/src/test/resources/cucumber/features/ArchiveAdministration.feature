Feature: Administer archives and read or redact archived history

  Background:
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given a resolved invoice with a published execution and a completed callback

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

  Scenario: A sender cannot archive records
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

  Scenario: Recovery detail still reads archived attempts
    Given an archive is queued with a cutoff of 30 days ago
    Given a committed archive batch before interruption
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/recovery/BillingService/Invoices/transactions/459d4063-fbae-41d5-96cf-9b70aa90f311"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.history[0].outcome" = "DELIVERED"
    Then the recovery response excludes customer data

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

  Scenario: Payload redaction still works after retry history is archived
    Given an archive is queued with a cutoff of 30 days ago
    Given a committed archive batch before interruption
    When retention processes resolved transactions through "2099-01-01T00:00:00Z"
    Then retention redacted 1 transaction
    Then Transaction table column "original" = "null"
    Then archive_entries table has one record
    Then archived_attempts table column "http_status" = "200"
