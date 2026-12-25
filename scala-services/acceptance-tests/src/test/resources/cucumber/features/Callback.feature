Feature: The callback service feature

  Scenario: As a user I would like to add http Callback
    Given callback payload as
      """
      {
        "name": "BillingInvoiceCallback",
        "endpoint": {
          "http": {
            "url": "https://billing.example.com/api/v1/invoices/retry"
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
    Then Callback table column "endpoint.http.url" = "https://billing.example.com/api/v1/invoices/retry"
