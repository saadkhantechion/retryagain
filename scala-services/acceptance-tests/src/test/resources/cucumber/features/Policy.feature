Feature: The policy service feature

  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingInvoiceCallback',
              '{"http":{"url":"https://billing.example.com/api/v1/invoices/retry"}}'::jsonb);
      """

  Scenario: As a user I would like to add a policy with a fixed retry interval
    Given policy payload as
      """
      {
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "retryCount": 3,
        "retryExpirySeconds": 3600,
        "retryInterval": {"fixed":{"intervalSeconds":30}},
        "callbackId": "d5954046-3fbc-4b1b-8e8b-3599dd505632"
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body.jsonpath "$.version" = "1"
    Then I should get ManagementService Response body.jsonpath "$.definition.retryCount" = "3"
    Then I should get ManagementService Response body.jsonpath "$.definition.retryExpirySeconds" = "3600"
    Then Policy table column "retry_expiry_seconds" = "3600"
    Then Policy table has one record
    Then Policy table column "service" = "BillingService"
    Then Policy table column "grp" = "InvoiceGeneration"
    Then Policy table column "callback_id" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then Policy table column "version" = "1"
    Then Policy table column "retry_count" = "3"
    Then Policy table column "delay_seconds" = "30"
    Then Policy table column "retry_interval.fixed.intervalSeconds" = "30"

  Scenario: As a user I would like to add a policy with a backoff retry interval
    Given policy payload as
      """
      {
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "retryCount": 3,
        "retryInterval": {"backoff":{"initialDelaySeconds":10,"multiplier":2,"maxDelaySeconds":120}},
        "callbackId": "d5954046-3fbc-4b1b-8e8b-3599dd505632"
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body.jsonpath "$.version" = "1"
    Then I should get ManagementService Response body.jsonpath "$.definition.retryCount" = "3"
    Then Policy table has one record
    Then Policy table column "service" = "BillingService"
    Then Policy table column "grp" = "InvoiceGeneration"
    Then Policy table column "callback_id" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then Policy table column "version" = "1"
    Then Policy table column "retry_count" = "3"
    Then Policy table column "delay_seconds" = "10"
    Then Policy table column "retry_interval.backoff.initialDelaySeconds" = "10"
    Then Policy table column "retry_interval.backoff.multiplier" = "2"
    Then Policy table column "retry_interval.backoff.maxDelaySeconds" = "120"

  Scenario: As a user I would like to retrieve a policy by service and group
    Given the follow sql statements
      """
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval)
      VALUES ('BillingService', 'InvoiceGeneration', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb);
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.version" = "1"
    Then I should get ManagementService Response body.jsonpath "$.definition.transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.definition.transactionGroupName" = "InvoiceGeneration"
    Then I should get ManagementService Response body.jsonpath "$.definition.callbackId" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then I should get ManagementService Response body.jsonpath "$.definition.retryCount" = "3"
    Then I should get ManagementService Response body.jsonpath "$.definition.retryInterval.fixed.intervalSeconds" = "30"

  Scenario: As a user I would like to delete a policy
    Given the follow sql statements
      """
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval)
      VALUES ('BillingService', 'InvoiceGeneration', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb);
      """
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then Policy table has 0 records
    Then Callback table has one record

  Scenario: As a user I would like to update a policy
    Given the follow sql statements
      """
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval)
      VALUES ('BillingService', 'InvoiceGeneration', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb);
      """
    Given policy payload as
      """
      {
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "retryCount": 5,
        "retryInterval": {"backoff":{"initialDelaySeconds":10,"multiplier":2,"maxDelaySeconds":120}},
        "callbackId": "d5954046-3fbc-4b1b-8e8b-3599dd505632"
      }
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.version" = "2"
    Then I should get ManagementService Response body.jsonpath "$.definition.retryCount" = "5"
    Then Policy table has one record
    Then Policy table column "service" = "BillingService"
    Then Policy table column "grp" = "InvoiceGeneration"
    Then Policy table column "callback_id" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then Policy table column "version" = "2"
    Then configuration_history table has 3 records
    Then Policy table column "retry_count" = "5"
    Then Policy table column "delay_seconds" = "10"
    Then Policy table column "retry_interval.backoff.initialDelaySeconds" = "10"
    Then Policy table column "retry_interval.backoff.multiplier" = "2"
    Then Policy table column "retry_interval.backoff.maxDelaySeconds" = "120"

  Scenario: As a user I would like to retrieve all policies
    Given the follow sql statements
      """
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval)
      VALUES ('BillingService', 'InvoiceGeneration', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval)
      VALUES ('BillingService', 'Refunds', 1, 10, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 5,
              '{"backoff":{"initialDelaySeconds":10,"multiplier":2,"maxDelaySeconds":120}}'::jsonb);
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/policies"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.policies.length()" = "2"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].definition.transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].definition.transactionGroupName" = "InvoiceGeneration"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].definition.retryCount" = "3"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].definition.retryInterval.fixed.intervalSeconds" = "30"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].definition.callbackId" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].definition.transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].definition.transactionGroupName" = "Refunds"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].definition.retryCount" = "5"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].definition.retryInterval.backoff.initialDelaySeconds" = "10"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].definition.callbackId" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"

  Scenario: Reject a non-positive retry lifetime
    Given policy payload as
      """
      {
        "transactionServiceName": "BillingService",
        "transactionGroupName": "InvoiceGeneration",
        "retryCount": 3,
        "retryExpirySeconds": 0,
        "retryInterval": {"fixed":{"intervalSeconds":30}},
        "callbackId": "d5954046-3fbc-4b1b-8e8b-3599dd505632"
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then Policy table has 0 records

  Scenario Outline: Register <kind> with a business calendar
    Given policy payload as
      """
      {"transactionServiceName":"BillingService","transactionGroupName":"Invoices",
       "callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","retryCount":3,"retryInterval":<interval>,
       "businessCalendar":{"timeZone":"America/New_York","weekdays":[1,2,3,4,5],"opensAt":"09:00","closesAt":"17:00","holidays":["2026-01-01"]}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then Policy table column "delay_seconds" = "<delay>"
    Then Policy table column "business_calendar.timeZone" = "America/New_York"
    Then I should get ManagementService Response body.jsonpath "$.definition.businessCalendar.holidays[0]" = "2026-01-01"

    Examples:
      | kind     | interval                               | delay |
      | sequence | {"sequence":{"delaysSeconds":[5,9,3]}} | 5     |
      | manual   | {"manual":{}}                          | null  |

  Scenario Outline: Reject <reason> before writing a policy
    Given policy payload as
      """
      {"transactionServiceName":"BillingService","transactionGroupName":"Invoices",
       "callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","retryCount":3,"retryInterval":{"sequence":{"delaysSeconds":<delays>}},
       "businessCalendar":{"timeZone":"<zone>","weekdays":<days>,"opensAt":"09:00","closesAt":"<end>","holidays":<holidays>}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then Policy table has 0 records

    Examples:
      | reason         | delays  | zone   | days  | end   | holidays       |
      | count mismatch | [1,2]   | UTC    | [1]   | 17:00 | []             |
      | zero delay     | [1,0,3] | UTC    | [1]   | 17:00 | []             |
      | bad zone       | [1,2,3] | Bad/TZ | [1]   | 17:00 | []             |
      | no weekdays    | [1,2,3] | UTC    | []    | 17:00 | []             |
      | duplicate day  | [1,2,3] | UTC    | [2,2] | 17:00 | []             |
      | invalid day    | [1,2,3] | UTC    | [8]   | 17:00 | []             |
      | empty window   | [1,2,3] | UTC    | [1]   | 09:00 | []             |
      | invalid date   | [1,2,3] | UTC    | [1]   | 17:00 | ["2026-02-30"] |
