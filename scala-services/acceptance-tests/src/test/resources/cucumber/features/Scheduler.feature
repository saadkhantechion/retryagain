Feature: Scheduler management

  Scenario: As a user I would like to create a scheduler
    Given scheduler payload as
      """
      {"name":"Billing"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/schedulers"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body id is not null
    Then I should get ManagementService Response body.jsonpath "$.name" = "Billing"
    Then I should get ManagementService Response body.jsonpath "$.policies.length()" = "0"
    Then Scheduler table has one record
    Then Scheduler table column "name" = "Billing"

  Scenario: As a user I would like to retrieve a scheduler by id
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.id" = "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then I should get ManagementService Response body.jsonpath "$.name" = "Billing"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].transactionGroupName" = "Invoices"

  Scenario: As a user I would like to retrieve all schedulers
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO schedulers (id, name) VALUES ('b0ef4519-69d4-44ed-80fb-50d26985b007', 'Orders');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/schedulers"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.schedulers.length()" = "2"
    Then I should get ManagementService Response body.jsonpath "$.schedulers[0].id" = "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then I should get ManagementService Response body.jsonpath "$.schedulers[0].name" = "Billing"
    Then I should get ManagementService Response body.jsonpath "$.schedulers[0].policies.length()" = "1"
    Then I should get ManagementService Response body.jsonpath "$.schedulers[1].id" = "b0ef4519-69d4-44ed-80fb-50d26985b007"
    Then I should get ManagementService Response body.jsonpath "$.schedulers[1].name" = "Orders"
    Then I should get ManagementService Response body.jsonpath "$.schedulers[1].policies.length()" = "0"

  Scenario: As a user I would like to rename a scheduler without changing its policies
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given scheduler payload as
      """
      {"name":"BillingRetries"}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.id" = "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].transactionGroupName" = "Invoices"
    Then Scheduler table column "name" = "BillingRetries"

  Scenario: As a user I would like to attach two policies to a scheduler
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Refunds', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, NULL);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, NULL);
      """
    Given scheduler payload as
      """
      {
        "policies": [
          {"transactionServiceName":"BillingService","transactionGroupName":"Refunds"},
          {"transactionServiceName":"BillingService","transactionGroupName":"Invoices"}
        ]
      }
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.id" = "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then I should get ManagementService Response body.jsonpath "$.name" = "Billing"
    Then I should get ManagementService Response body.jsonpath "$.policies.length()" = "2"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].transactionGroupName" = "Invoices"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].transactionGroupName" = "Refunds"
    Then policy "BillingService" in group "Invoices" has scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then policy "BillingService" in group "Refunds" has scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251"

  Scenario: As a user I would like to detach all policies from a scheduler
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given scheduler payload as
      """
      {"policies":[]}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.policies.length()" = "0"
    Then Policy table column "scheduler_id" = "null"

  Scenario: As a user I would like to delete a scheduler without deleting its policies
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then Scheduler table has 0 records
    Then Policy table has one record
    Then Policy table column "scheduler_id" = "null"

  Scenario: As a user I would like to keep existing assignments when a policy is missing
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO schedulers (id, name) VALUES ('b0ef4519-69d4-44ed-80fb-50d26985b007', 'Orders');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Orders', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'b0ef4519-69d4-44ed-80fb-50d26985b007');
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Refunds', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, NULL);
      """
    Given scheduler payload as
      """
      {
        "policies": [
          {"transactionServiceName":"BillingService","transactionGroupName":"Refunds"},
          {"transactionServiceName":"BillingService","transactionGroupName":"Missing"}
        ]
      }
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404
    Then policy "BillingService" in group "Invoices" has scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then policy "BillingService" in group "Orders" has scheduler "b0ef4519-69d4-44ed-80fb-50d26985b007"
    Then policy "BillingService" in group "Refunds" has scheduler "null"

  Scenario: As a user I would like to keep existing assignments when a policy is already assigned
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO schedulers (id, name) VALUES ('b0ef4519-69d4-44ed-80fb-50d26985b007', 'Orders');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Orders', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'b0ef4519-69d4-44ed-80fb-50d26985b007');
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Refunds', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, NULL);
      """
    Given scheduler payload as
      """
      {
        "policies": [
          {"transactionServiceName":"BillingService","transactionGroupName":"Refunds"},
          {"transactionServiceName":"BillingService","transactionGroupName":"Orders"}
        ]
      }
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251/policies"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then policy "BillingService" in group "Invoices" has scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then policy "BillingService" in group "Orders" has scheduler "b0ef4519-69d4-44ed-80fb-50d26985b007"
    Then policy "BillingService" in group "Refunds" has scheduler "null"

  Scenario: Retrieve a scheduler with two assigned policies
    Given the follow sql statements
      """
      INSERT INTO schedulers (id, name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251', 'Billing');
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingCallback',
              '{"http":{"url":"https://billing.example.com/retry"}}'::jsonb);
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Refunds', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      INSERT INTO policies (service, grp, version, delay_seconds, callback_id, retry_count, retry_interval, scheduler_id)
      VALUES ('BillingService', 'Invoices', 1, 30, 'd5954046-3fbc-4b1b-8e8b-3599dd505632', 3,
              '{"fixed":{"intervalSeconds":30}}'::jsonb, 'ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.id" = "ba204ab2-a5ee-4d24-bac9-a449b2b03251"
    Then I should get ManagementService Response body.jsonpath "$.name" = "Billing"
    Then I should get ManagementService Response body.jsonpath "$.policies.length()" = "2"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].transactionGroupName" = "Invoices"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].transactionServiceName" = "BillingService"
    Then I should get ManagementService Response body.jsonpath "$.policies[1].transactionGroupName" = "Refunds"

  Scenario Outline: Request scheduler <action>
    Given the follow sql statements
      """
      INSERT INTO schedulers(id,name,running) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing',<before>);
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251/<action>"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then Scheduler table column "running" = "<after>"

    Examples:
      | action | before | after |
      | start  | false  | true  |
      | stop   | true   | false |
      | start  | true   | true  |
      | stop   | false  | false |
