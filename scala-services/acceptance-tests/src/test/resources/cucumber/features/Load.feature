@load
Feature: Bounded work under load

  Background:
    Given the follow sql statements
      """
      INSERT INTO schedulers (id,name,running) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing',true);
      INSERT INTO callbacks (id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','BillingCallback','{"http":{"url":"https://billing.example.com"}}');
      INSERT INTO policies (service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,scheduler_id)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,
              '{"fixed":{"intervalSeconds":30}}','ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    Given ManagementService Http Request Method Post

  Scenario: Concurrent ingestion and duplicate submissions register each identity once
    When the receiver handles the load sample with duplicate submissions
    Then each load identity has one registration and one replay

  Scenario: Concurrent scheduler polls drain a due backlog in bounded batches
    Given a load sample of due transactions
    When scheduler workers drain the load sample
    Then each load identity has one queued execution

  Scenario: Bulk processing drains all generations including the final partial batch
    Given a load sample of due transactions
    Given a bulk retry preview for all matching transactions
    Given the load batch settings for confirmation
    Given the bulk retry was already confirmed
    When the bulk worker drains the load sample
    Then each load identity has one audited replay
    Then bulk_retry table column "status" = "COMPLETED"
    Then bulk_outbox table has 0 records
