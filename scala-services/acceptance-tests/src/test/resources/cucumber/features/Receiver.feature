Feature: The receiver service feature

  Scenario Outline: As a user I would like to post a failed transaction with payload format <format>
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingInvoiceCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, retry_expiry_seconds)
      VALUES ('BillingService', 'InvoiceGeneration', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 3600);
      """
    Given transaction payload as
      """
      {
        "contractVersion": "1.0",
        "transactionUUID": "459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "transactionTimestamp": "2026-12-25T12:00:00Z",
        "transactionStatus": "FAILED",
        "transactionCorrelationId": "trace-123",
        "transactionFailureCode": "TIMEOUT",
        "transactionFailureMessage": "Request timed out",
        "transactionMetadata": {"source":"billing","attempt":1},
        "transactionPayload": <payload>
      }
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    Given ReceiverService Http Request Header Accept = "text/plain"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 202
    Then I should get ReceiverService Response body = "PENDING"
    Then retry_management table has one record
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "attempts" = "0"
    Then retry_management table column "callback_version" = "1"
    Then retry_management table column "callback_id_snapshot" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then retry_management table column "policy_version" = "1"
    Then retry_management table column "retry_limit" = "3"
    Then retry_management table column "interval_snapshot.fixed.intervalSeconds" = "30"
    Then retry_management table column "callback_snapshot.http.url" = "https://billing.example.com/retry"
    Then retry deadline is 3600 seconds after registration
    Then Transaction table has one record
    Then Transaction table column "service" = "BillingService"
    Then Transaction table column "grp" = "InvoiceGeneration"
    Then Transaction table column "id" = "459d4063-fbae-41d5-96cf-9b70aa90f311"
    Then Transaction table column "occurred_at" = "2026-12-25T12:00:00+00:00"
    Then Transaction table column "status" = "FAILED"
    Then Transaction table column "contract_version" = "1.0"
    Then Transaction table column "correlation_id" = "trace-123"
    Then Transaction table column "failure_code" = "TIMEOUT"
    Then Transaction table column "failure_message" = "Request timed out"
    Then Transaction table column "metadata.source" = "billing"
    Then Transaction table column "metadata.attempt" = "1"
    Then Transaction table column "original" = '<stored>'

    Examples:
      | format | payload              | stored             |
      | JSON   | {"example": true}    | {"example": true}  |
      | XML    | "<data>abc</data>"   | <data>abc</data>   |
      | text   | "plain text"         | plain text         |
      | Base64 | "YWJjZA=="           | YWJjZA==           |

  Scenario Outline: Replaying a registered <format> failure returns its existing retry state
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingInvoiceCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, retry_expiry_seconds)
      VALUES ('BillingService', 'InvoiceGeneration', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 3600);
      INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT 'BillingService','InvoiceGeneration','459d4063-fbae-41d5-96cf-9b70aa90f311',
             '<stored>', <native>, body - 'transactionPayload', '2026-12-25T12:00:00Z','FAILED'
      FROM (SELECT '{
        "contractVersion": "1.0",
        "transactionUUID": "459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "transactionTimestamp": "2026-12-25T12:00:00Z",
        "transactionStatus": "FAILED",
        "transactionCorrelationId": "trace-123",
        "transactionFailureCode": "TIMEOUT",
        "transactionFailureMessage": "Request timed out",
        "transactionMetadata": {"source":"billing","attempt":1},
        "transactionPayload": <payload>
      }'::jsonb AS body) fixture;
      INSERT INTO retry_management (service,grp,id,policy_id,policy_version,retry_limit,attempts,state,due,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,1,'PENDING',now(),2
      FROM policies;
      """
    Given transaction payload as
      """
      {
        "contractVersion": "1.0",
        "transactionUUID": "459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "transactionTimestamp": "2026-12-25T12:00:00Z",
        "transactionStatus": "FAILED",
        "transactionCorrelationId": "trace-123",
        "transactionFailureCode": "TIMEOUT",
        "transactionFailureMessage": "Request timed out",
        "transactionMetadata": {"source":"billing","attempt":1},
        "transactionPayload": <payload>
      }
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    Given ReceiverService Http Request Header Accept = "text/plain"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 200
    Then I should get ReceiverService Response body = "PENDING"
    Then Transaction table has one record
    Then retry_management table has one record
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "revision" = "2"

    Examples:
      | format | payload            | stored            | native |
      | JSON   | {"example": true}  | {"example": true} | true   |
      | XML    | "<data>abc</data>" | <data>abc</data>  | false  |
      | text   | "plain text"       | plain text        | false  |
      | Base64 | "YWJjZA=="         | YWJjZA==          | false  |

  Scenario: Reject transaction metadata that is not a JSON object
    Given transaction payload as
      """
      {
        "contractVersion": "1.0",
        "transactionUUID": "459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "transactionTimestamp": "2026-12-25T12:00:00Z",
        "transactionStatus": "FAILED",
        "transactionMetadata": "invalid metadata",
        "transactionPayload": "opaque"
      }
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 400
    Then Transaction table has 0 records

  Scenario Outline: Snapshot <strategy> when a failure arrives
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint) VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Billing','{"noop":{}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,business_calendar)
      VALUES ('BillingService','Invoices',1,<delay>,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'<interval>',
        '{"timeZone":"UTC","weekdays":[1,2,3,4,5],"opensAt":"09:00","closesAt":"17:00"}');
      """
    Given transaction payload as
      """
      {"contractVersion":"1.0","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311",
       "transactionServiceName":"BillingService","transactionGroupName":"Invoices",
       "transactionTimestamp":"2026-01-01T10:00:00Z","transactionStatus":"FAILED","transactionPayload":"opaque"}
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 202
    Then I should get ReceiverService Response body = "<state>"
    Then retry_management table column "state" = "<state>"
    Then retry_management table column "calendar_snapshot.timeZone" = "UTC"

    Examples:
      | strategy | delay | interval                               | state   |
      | manual   | null  | {"manual":{}}                          | MANUAL  |
      | sequence | 5     | {"sequence":{"delaysSeconds":[5,9,3]}} | PENDING |
