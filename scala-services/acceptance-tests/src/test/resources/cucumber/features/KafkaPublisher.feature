Feature: Authenticated Kafka publishing from Submit message
  Background:
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions/kafka"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    Given ReceiverService Http Request Header Accept = "text/plain"
    Given transaction payload as
      """
      {
        "contractVersion":"1.0",
        "transactionServiceName":"BillingService",
        "transactionGroupName":"Invoices",
        "transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionTimestamp":"2026-12-25T12:00:00Z",
        "transactionStatus":"FAILED",
        "transactionPayload":{"amount":9007199254740993},
        "clientExtension":"kept"
      }
      """

  Scenario: Preserve the original JSON and acknowledge only broker publication
    Given the Kafka publisher is online
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 202
    Then I should get ReceiverService Response body = "PUBLISHED"
    Then the original message was published with its scoped Kafka key
    Then transactions table has 0 records

  Scenario: Publishing is disabled when Kafka is not configured
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 422
    Then no Kafka message was published

  Scenario: A sender cannot publish to another configured service
    Given the Kafka publisher is online
    Given transaction payload as
      """
      {"contractVersion":"1.0","transactionServiceName":"Orders","transactionGroupName":"Invoices",
       "transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionTimestamp":"2026-12-25T12:00:00Z",
       "transactionStatus":"SUCCESS"}
      """
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 403
    Then no Kafka message was published

  Scenario: An unavailable broker cannot be mistaken for acceptance
    Given the Kafka publisher is offline
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 503
    Then no Kafka message was published
