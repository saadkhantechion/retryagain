Feature: Authenticate and authorize API callers

  Scenario Outline: Management rejects <identity> credentials before processing a write
    Given the API caller uses "<identity>" credentials
    Given scheduler payload as
      """
      {"name":"Billing"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/schedulers"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>
    Then Scheduler table has 0 records

    Examples:
      | identity       | status |
      | missing        | 401    |
      | malformed      | 401    |
      | expired        | 401    |
      | future         | 401    |
      | wrong issuer   | 401    |
      | wrong audience | 401    |
      | wrong key      | 401    |
      | ID token       | 401    |
      | sender         | 403    |

  Scenario Outline: An operator can read configuration but a sender cannot
    Given the API caller uses "<identity>" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | identity | status |
      | operator | 200    |
      | sender   | 403    |
      | missing  | 401    |

  Scenario Outline: The receiver denies <identity> credentials for <state> before storage
    Given the API caller uses "<identity>" credentials
    Given transaction payload as
      """
      {"contractVersion":"1.0","transactionServiceName":"BillingService","transactionGroupName":"Invoices",
       "transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionTimestamp":"2026-01-01T10:00:00Z",
       "transactionStatus":"<state>","transactionPayload":"opaque"}
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = <status>
    Then Transaction table has 0 records

    Examples:
      | identity      | state   | status |
      | missing       | FAILED  | 401    |
      | wrong key     | SUCCESS | 401    |
      | unbound       | FAILED  | 403    |
      | other service | FAILED  | 403    |
      | other service | SUCCESS | 403    |
      | operator      | SUCCESS | 403    |

  Scenario: Liveness does not require an access token
    Given the API caller uses "missing" credentials
    Given ReceiverService Http Request Method Get
    Given ReceiverService Http Request Url "/health"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 200

  Scenario Outline: Reject unsafe credential placement for <reason>
    Given callback payload as
      """
      {"name":"Billing","endpoint":{"http":<destination>}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then Callback table has 0 records

    Examples:
      | reason                  | destination                                                       |
      | user info               | {"url":"https://user:demo@example.org/retry"}                      |
      | token parameter         | {"url":"https://example.org/retry?access_token=demo"}              |
      | encoded credential name | {"url":"https://example.org/retry?%61pi_key=demo"}                 |
      | inline authorization    | {"url":"https://example.org/retry","authRef":"Bearer demo"}        |
      | cleartext credentials   | {"url":"http://example.org/retry","authRef":"billing"}             |

  Scenario: Store only the configured credential alias for an authenticated callback
    Given callback payload as
      """
      {"name":"Billing","endpoint":{"http":{"url":"https://example.org/retry","authRef":"billing"}}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body.jsonpath "$.callback.endpoint.http.authRef" = "billing"
    Then Callback table column "endpoint.http.authRef" = "billing"

  Scenario Outline: The client directory requires separate administration permission
    Given the API caller uses "<identity>" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/api-clients"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | identity | status |
      | missing  | 401    |
      | operator | 403    |
      | sender   | 403    |

  Scenario Outline: Reject invalid client registration before calling the issuer
    Given the API caller uses "client admin" credentials
    Given client payload as
      """
      {"clientId":"<id>","transactionServiceName":"<service>"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/api-clients"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400

    Examples:
      | id          | service |
      | bad/id      | Billing |
      | billing-app |         |
