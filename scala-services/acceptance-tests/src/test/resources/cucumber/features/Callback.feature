Feature: The callback service feature

  Scenario Outline: As a user I would like to add http Callback
    Given callback payload as
      """
      {
        "name": "BillingInvoiceCallback",
        "endpoint": {
          "http": {
            "url": "<url>"
          }
        }
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body
    Then I should get ManagementService Response body callback is not null
    Then Callback table has one record
    Then Callback table column "name" = "BillingInvoiceCallback"
    Then Callback table column "callback_type" = "http"
    Then Callback table column "endpoint.http.url" = "<url>"

    Examples:
      | url                                               |
      | https://billing.example.com/api/v1/invoices/retry |
      | http://orders.example.org:9090/retry?group=web    |

  Scenario: As a user I would like to add kinesis Callback
    Given callback payload as
      """
      {
        "name": "BillingInvoiceKinesisCallback",
        "endpoint": {
          "kinesis": {
            "streamName": "billing-invoice-retries",
            "region": "us-east-1",
            "roleRef": "billing-retry-writer"
          }
        }
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body
    Then I should get ManagementService Response body callback is not null
    Then Callback table has one record
    Then Callback table column "name" = "BillingInvoiceKinesisCallback"
    Then Callback table column "callback_type" = "kinesis"
    Then Callback table column "endpoint.kinesis.streamName" = "billing-invoice-retries"
    Then Callback table column "endpoint.kinesis.region" = "us-east-1"
    Then Callback table column "endpoint.kinesis.roleRef" = "billing-retry-writer"
