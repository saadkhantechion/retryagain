Feature: Configuration revisions
  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint) VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Original','{"http":{"url":"https://billing.example.com/v1"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      VALUES ('BillingService','InvoiceGeneration',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'{"fixed":{"intervalSeconds":30}}');
      """

  Scenario: A no-op edit creates no extra revision
    Given callback payload as
      """
      {"name":"Original","endpoint":{"http":{"url":"https://billing.example.com/v1"}}}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then configuration_history table has 2 records

  Scenario: Read callback history newest first
    Given the follow sql statements
      """
      UPDATE callbacks SET name='Current';
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632/history"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.entries[0].version" = "2"
    Then I should get ManagementService Response body.jsonpath "$.entries[1].definition.name" = "Original"

  Scenario: Policy history retains initial retry settings
    Given the follow sql statements
      """
      UPDATE policies SET version=2,retry_count=5;
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy/history"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.entries[0].definition.retryCount" = "5"
    Then I should get ManagementService Response body.jsonpath "$.entries[1].definition.retryCount" = "3"

  Scenario: Changing a callback leaves pending work on its registered version
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,'{"contractVersion":"1.0"}',now(),'FAILED' FROM policies;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,callback_snapshot,callback_id_snapshot,callback_version)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,'PENDING',now(),endpoint,c.id,callback_version
      FROM policies p JOIN callbacks c ON c.id=p.callback_id;
      """
    Given callback payload as
      """
      {"name":"Current","endpoint":{"http":{"url":"https://billing.example.com/v2"}}}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then Callback table column "callback_version" = "2"
    Then retry_management table column "callback_version" = "1"
    Then retry_management table column "callback_snapshot.http.url" = "https://billing.example.com/v1"

  Scenario: A calendar-only policy edit increments the version
    Given policy payload as
      """
      {"transactionServiceName":"BillingService","transactionGroupName":"InvoiceGeneration",
       "callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","retryCount":3,"retryInterval":{"fixed":{"intervalSeconds":30}},
       "businessCalendar":{"timeZone":"UTC","weekdays":[1,2,3],"opensAt":"09:00","closesAt":"17:00"}}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then Policy table column "version" = "2"
    Then Policy table column "business_calendar.opensAt" = "09:00"

  Scenario: History contains the calendar and custom delays of the new version
    Given the follow sql statements
      """
      UPDATE policies SET version=2,delay_seconds=10,retry_interval='{"sequence":{"delaysSeconds":[10,20,30]}}',
        business_calendar='{"timeZone":"UTC","weekdays":[1],"opensAt":"09:00","closesAt":"17:00"}';
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy/history"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.entries[0].definition.retryInterval.sequence.delaysSeconds[1]" = "20"
    Then I should get ManagementService Response body.jsonpath "$.entries[0].definition.businessCalendar.timeZone" = "UTC"
    Then I should get ManagementService Response body.jsonpath "$.entries[1].definition.retryInterval.fixed.intervalSeconds" = "30"

  Scenario: Retrieve a saved manual-only policy and its calendar
    Given the follow sql statements
      """
      UPDATE policies SET version=2,delay_seconds=null,retry_interval='{"manual":{}}',
        business_calendar='{"timeZone":"UTC","weekdays":[1],"opensAt":"09:00","closesAt":"17:00"}';
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/services/BillingService/groups/InvoiceGeneration/policy"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.definition.retryInterval.manual" = "{}"
    Then I should get ManagementService Response body.jsonpath "$.definition.businessCalendar.weekdays[0]" = "1"
