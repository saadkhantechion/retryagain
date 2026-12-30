Feature: Retention of resolved transaction data

  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Billing','{"http":{"url":"https://example.org"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'{"fixed":{"intervalSeconds":30}}');
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,
        '{"contractVersion":"1.0","transactionFailureMessage":"private","transactionMetadata":{"key":"value"}}',
        '2025-01-01T00:00:00Z','SUCCESS');
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision,updated_at,callback_snapshot)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,3,'RESOLVED',4,
        '2026-01-01T12:00:00Z','{"http":{"url":"https://example.org"}}' FROM policies;
      """

  Scenario: At the resolution cutoff discard customer data but keep the terminal identity
    When retention processes resolved transactions through "2026-01-01T12:00:00Z"
    Then retention redacted 1 transaction
    Then Transaction table column "original" = "null"
    Then Transaction table column "metadata" = "null"
    Then Transaction table column "failure_message" = "null"
    Then Transaction table column "contract_version" = "1.0"
    Then Transaction table column "status" = "SUCCESS"
    Then retry_management table column "callback_snapshot" = "null"
    Then retry_management table column "state" = "RESOLVED"
    Then retry_management table column "revision" = "4"

  Scenario: Use the time of resolution even if the sender timestamp is old
    When retention processes resolved transactions through "2026-01-01T11:59:59Z"
    Then retention redacted 0 transactions
    Then Transaction table column "original" = "opaque"
    Then Transaction table column "metadata.key" = "value"

  Scenario Outline: Keep unresolved <state> work available for recovery
    Given the follow sql statements
      """
      UPDATE transactions SET status='FAILED';
      UPDATE retry_management SET state='<state>',attempts=<attempts>,due=<due>,expires_at=now();
      """
    When retention processes resolved transactions through "2026-02-01T00:00:00Z"
    Then retention redacted 0 transactions
    Then Transaction table column "original" = "opaque"
    Then Transaction table column "redacted_at" = "null"

    Examples:
      | state     | attempts | due   |
      | PENDING   | 0        | now() |
      | QUEUED    | 0        | null  |
      | EXPIRED   | 1        | null  |
      | EXHAUSTED | 3        | null  |

  Scenario: Repeating a sweep leaves previously redacted rows untouched
    Given the follow sql statements
      """
      UPDATE transactions SET original=null,redacted_at=now(),original_context='{"contractVersion":"1.0"}';
      """
    When retention processes resolved transactions through "2026-02-01T00:00:00Z"
    Then retention redacted 0 transactions

  Scenario: A duplicate failure cannot restore a discarded payload
    Given the follow sql statements
      """
      UPDATE transactions SET original=null,redacted_at=now(),original_context='{"contractVersion":"1.0"}';
      """
    Given transaction payload as
      """
      {"contractVersion":"1.0","transactionServiceName":"BillingService","transactionGroupName":"Invoices",
       "transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionTimestamp":"2026-01-01T10:00:00Z",
       "transactionStatus":"FAILED","transactionPayload":"opaque"}
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 200
    Then I should get ReceiverService Response body = "RESOLVED"
    Then Transaction table column "original" = "null"
    Then retry_management table column "revision" = "4"
