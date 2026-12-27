Feature: Cognito console login

  Scenario: Discover the public app client before signing in
    Given the API caller uses "pool missing" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/login"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.clientId" = "console"

  Scenario Outline: Verify signed access tokens before tenant role lookup
    Given the follow sql statements
      """
      INSERT INTO tenant_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "<identity>" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/<path>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | identity        | path      | status |
      | pool member     | callbacks | 200    |
      | pool member     | users     | 403    |
      | pool id         | callbacks | 401    |
      | pool client     | callbacks | 401    |
      | pool ambiguous  | callbacks | 401    |
      | pool other      | callbacks | 403    |
      | pool platform   | callbacks | 401    |
      | pool expired    | callbacks | 401    |
      | pool forged     | callbacks | 401    |
      | pool missing    | callbacks | 401    |

  Scenario: Bootstrap first administrator without an existing user
    Given the API caller uses "pool bootstrap" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/users"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200

  Scenario Outline: Platform login requires a platform group
    Given the API caller uses "<identity>" credentials
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/platform/tenants"
    Given PlatformService Http Request Header Host = "admin.retryagain.test"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = <status>

    Examples:
      | identity      | status |
      | pool platform | 200    |
      | pool member   | 401    |

  Scenario Outline: Only the assigned Cognito machine client can send failures
    Given the API caller uses "<identity>" credentials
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
        "transactionServiceName": "<service>",
        "transactionGroupName": "InvoiceGeneration",
        "transactionTimestamp": "2026-12-25T12:00:00Z",
        "transactionStatus": "FAILED",
        "transactionCorrelationId": "trace-123",
        "transactionFailureCode": "TIMEOUT",
        "transactionFailureMessage": "Request timed out",
        "transactionMetadata": {"source":"billing","attempt":1},
        "transactionPayload": "opaque"
      }
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    Given ReceiverService Http Request Header Accept = "text/plain"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = <status>
    Then Transaction table has <rows> records

    Examples:
      | identity                   | service        | status | rows |
      | pool machine               | BillingService | 202    | 1    |
      | pool machine               | OtherService   | 403    | 0    |
      | pool machine missing scope | BillingService | 401    | 0    |
      | pool machine id            | BillingService | 401    | 0    |
      | pool member                | BillingService | 401    | 0    |
