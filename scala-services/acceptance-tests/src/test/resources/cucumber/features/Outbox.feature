Feature: Publishing retry execution references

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
              '{"contractVersion":"1.0"}','2026-01-01T09:00:00Z','FAILED');
      UPDATE policies SET policy_uuid='55afeca8-2d67-4174-939a-05bafee61cf5',version=2;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,1,retry_count,'QUEUED',3 FROM policies;
      INSERT INTO retry_outbox(execution_id,retry_management_id,revision,created_at)
      SELECT 'cd822836-7745-4ce2-b005-667f5b2721ee',retry_management_id,revision,now() FROM retry_management;
      """

  Scenario: Concurrent publishers send a single reference for the registered policy version
    When 2 outbox workers attempt publication with "broker available"
    Then the broker received the original execution reference once
    Then retry_outbox table column "publication_token" = "null"
    Then retry_management table column "attempts" = "0"

  Scenario: A broker outage leaves the queued reference unpublished
    When 1 outbox worker attempt publication with "broker unavailable"
    Then the publisher reports a broker outage
    Then the broker received no execution request
    Then retry_outbox table column "published_at" = "null"
    Then retry_management table column "state" = "QUEUED"
    Then retry_management table column "attempts" = "0"

  Scenario: A crash after sending but before recording acknowledgment reuses the same execution ID
    Given the follow sql statements
      """
      UPDATE retry_outbox SET publication_token=gen_random_uuid(),available_at=now()-interval '1 second';
      """
    When 1 outbox worker attempt publication with "broker available"
    Then the broker received the original execution reference once

  Scenario Outline: Do not publish <reason> references
    Given the follow sql statements
      """
      <setup>
      """
    When 1 outbox worker attempt publication with "broker available"
    Then the broker received no execution request

    Examples:
      | reason        | setup                                                                                  |
      | acknowledged  | UPDATE retry_outbox SET published_at=now();                                            |
      | reserved      | UPDATE retry_outbox SET publication_token=gen_random_uuid(),available_at=now()+interval '1 hour'; |
      | stale         | UPDATE retry_management SET revision=4;                                                |
      | successful    | UPDATE transactions SET status='SUCCESS';                                              |
      | expired       | UPDATE retry_management SET expires_at=now()-interval '1 second';                      |

  Scenario: An old publisher cannot acknowledge a replacement worker's reservation
    Given the follow sql statements
      """
      UPDATE retry_outbox SET publication_token=gen_random_uuid(),available_at=now()+interval '30 seconds';
      """
    When the previous publisher acknowledges its delivery
    Then the old acknowledgment is rejected
    Then retry_outbox table column "published_at" = "null"
