@isolation
Feature: Isolate business operations by tenant schema

  Scenario: The test runner selects the default tenant automatically
    When I inspect the current business schema
    Then the active schema belongs to "default"

  Scenario: Globex cannot list an Acme callback
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://acme.example.com"}}');
      """
    Given the current tenant is "globex"
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.callbacks.length()" = "0"
    Then tenant "acme" has 1 records in callbacks

  Scenario: Two tenants can register the same callback name independently
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://acme.example.com"}}');
      """
    Given the current tenant is "globex"
    Given callback payload as
      """
      {"name":"Billing","endpoint":{"http":{"url":"https://globex.example.com"}}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then tenant "acme" has callbacks column "endpoint.http.url" equal to "https://acme.example.com"
    Then tenant "globex" has callbacks column "endpoint.http.url" equal to "https://globex.example.com"

  Scenario: Globex cannot delete an Acme callback by UUID
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint) VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Billing','{"http":{"url":"https://acme.example.com"}}');
      """
    Given the current tenant is "globex"
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404
    Then tenant "acme" has 1 records in callbacks
    Then tenant "globex" has 0 records in callbacks

  Scenario: Identical policies and transaction UUIDs are independent across tenants
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://acme.example.com"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'BillingService','Invoices',1,30,id,3,'{"fixed":{"intervalSeconds":30}}' FROM callbacks;
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,'{"contractVersion":"1.0"}',now(),'SUCCESS');
      """
    Given the current tenant is "globex"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://globex.example.com"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'BillingService','Invoices',1,30,id,3,'{"fixed":{"intervalSeconds":30}}' FROM callbacks;
      """
    Given transaction payload as
      """
      {"contractVersion":"1.0","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311",
       "transactionServiceName":"BillingService","transactionGroupName":"Invoices",
       "transactionTimestamp":"2026-12-25T12:00:00Z","transactionStatus":"FAILED","transactionPayload":"opaque"}
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 202
    Then tenant "acme" has transactions column "status" equal to "SUCCESS"
    Then tenant "globex" has transactions column "status" equal to "FAILED"
    Then tenant "acme" has 0 records in retry_management
    Then tenant "globex" has 1 records in retry_management

  Scenario: Starting a scheduler affects only its owning tenant
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO schedulers(id,name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing');
      """
    Given the current tenant is "globex"
    Given the follow sql statements
      """
      INSERT INTO schedulers(id,name) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing');
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/schedulers/ba204ab2-a5ee-4d24-bac9-a449b2b03251/start"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then tenant "acme" has schedulers column "running" equal to "false"
    Then tenant "globex" has schedulers column "running" equal to "true"

  Scenario Outline: Connection reuse after a tenant transaction <outcome>
    When one pooled connection is reused by Globex after Acme <outcome>
    Then the same backend restores its search path and isolates the next read
    Then tenant "acme" has <count> records in schedulers
    Then tenant "globex" has 0 records in schedulers

    Examples:
      | outcome    | count |
      | commits    | 1     |
      | rolls-back | 0     |

  Scenario: A suspended tenant cannot open a business session
    Given the current tenant is "acme"
    Given the selected tenant is suspended
    When I request a business session for the selected tenant
    Then the database refuses the tenant session

  Scenario: An active registry row without a schema cannot fall back to public
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain,status)
      VALUES ('55555555-5555-5555-5555-555555555555','Missing','missing','ACTIVE');
      """
    Given the selected tenant has UUID "55555555-5555-5555-5555-555555555555"
    When I request a business session for the selected tenant
    Then the database refuses the tenant session

  Scenario: An unregistered tenant cannot open a business session
    Given the selected tenant has UUID "66666666-6666-6666-6666-666666666666"
    When I request a business session for the selected tenant
    Then the database refuses the tenant session

  Scenario: Reapplying a tenant migration preserves business data
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO schedulers(name) VALUES ('Existing');
      """
    When I migrate the selected tenant again
    Then tenant "acme" has schedulers column "name" equal to "Existing"
    Then tenant "globex" has 0 records in schedulers

  Scenario: Provisioning the registry again preserves default tenant suspension
    Given the selected tenant is suspended
    When the standalone migrator processes all registered tenants
    Then the default tenant remains suspended

  Scenario: Acme does not see the policy configuration of Globex
    Given the current tenant is "globex"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://globex.example.com"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'BillingService','Invoices',1,30,id,9,'{"fixed":{"intervalSeconds":30}}' FROM callbacks;
      """
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://acme.example.com"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'BillingService','Invoices',1,30,id,3,'{"fixed":{"intervalSeconds":30}}' FROM callbacks;
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/policies"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.policies.length()" = "1"
    Then I should get ManagementService Response body.jsonpath "$.policies[0].definition.retryCount" = "3"
