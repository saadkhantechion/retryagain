@isolation
Feature: Bind verified tenant credentials to the requested hostname

  Scenario Outline: Authorize management reads using the token and original Host
    Given the signed "operator" token is for "<claim>"
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Host = "<host>"
    Given ManagementService Http Request Header X-Forwarded-Host = "acme.retryagain.test"
    Given ManagementService Http Request Header X-Tenant-Id = "00000000-0000-0000-0000-000000000002"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | claim     | host                       | status |
      | acme      | acme.retryagain.test       | 200    |
      | acme      | ACME.RETRYAGAIN.TEST:443   | 200    |
      | acme      | globex.retryagain.test     | 403    |
      | globex    | acme.retryagain.test       | 403    |
      | acme      | acme.retryagain.test.evil  | 403    |
      | acme      | x.acme.retryagain.test     | 403    |
      | acme      | acme.retryagain.test:65536 | 403    |
      | acme      | unknown.retryagain.test    | 403    |
      | acme      | retryagain.test            | 403    |
      | absent    | acme.retryagain.test       | 403    |
      | unknown   | acme.retryagain.test       | 403    |
      | malformed | acme.retryagain.test       | 401    |

  Scenario: Shared deployment refuses a missing host
    Given the request has no Host header
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario: A mismatched administrator cannot write to either tenant
    Given the signed "operator" token is for "acme"
    Given ManagementService Http Request Header Host = "globex.retryagain.test"
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given callback payload as
      """
      {"name":"Billing","endpoint":{"http":{"url":"https://billing.example.com"}}}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
    Then tenant "acme" has 0 records in callbacks
    Then tenant "globex" has 0 records in callbacks
    Then tenant "default" has 0 records in callbacks

  Scenario: A sender with the right service cannot submit to a different tenant
    Given the current tenant is "globex"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Billing','{"http":{"url":"https://globex.example.com"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'BillingService','Invoices',1,30,id,3,'{"fixed":{"intervalSeconds":30}}' FROM callbacks;
      """
    Given the signed "sender" token is for "acme"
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
    Then I should get ReceiverService Http Response StatusCode = 403
    Then tenant "acme" has 0 records in transactions
    Then tenant "globex" has 0 records in transactions
    Then tenant "default" has 0 records in transactions

  Scenario Outline: The receiver checks tenant identity before processing the body
    Given the signed "sender" token is for "<claim>"
    Given ReceiverService Http Request Header Host = "acme.retryagain.test"
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = <status>

    Examples:
      | claim     | status |
      | absent    | 403    |
      | unknown   | 403    |
      | malformed | 401    |

  Scenario: A suspended tenant cannot use its existing management token
    Given the current tenant is "acme"
    Given the selected tenant is suspended
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/dashboard"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario: A suspended tenant cannot use its existing sender token
    Given the current tenant is "acme"
    Given the selected tenant is suspended
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 403

  Scenario: A pending tenant cannot use the management API
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      UPDATE platform.tenants SET status='PENDING' WHERE subdomain='acme';
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/policies"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario: Client administration permission cannot cross tenant boundaries
    Given the signed "client admin" token is for "acme"
    Given ManagementService Http Request Header Host = "globex.retryagain.test"
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/api-clients"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario Outline: Platform operations require an unbound platform identity and the admin hostname
    Given the signed "<identity>" token is for "acme"
    Given PlatformService Http Request Header Host = "<host>"
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/platform/tenants"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = <status>

    Examples:
      | identity       | host                  | status |
      | platform admin | admin.retryagain.test | 200    |
      | platform admin | acme.retryagain.test  | 403    |
      | bound platform | admin.retryagain.test | 403    |
      | operator       | admin.retryagain.test | 403    |

  Scenario Outline: A dedicated installation accepts only its configured tenant
    Given the deployment is dedicated to the default tenant
    Given the signed "operator" token is for "<claim>"
    Given ManagementService Http Request Header Host = "localhost:8081"
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | claim   | status |
      | default | 200    |
      | acme    | 403    |
      | absent  | 403    |

  Scenario: A shared route keeps simultaneous tenant requests isolated
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('acme','{"http":{"url":"https://acme.example.com"}}');
      """
    Given the current tenant is "globex"
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('globex','{"http":{"url":"https://globex.example.com"}}');
      """
    When Acme and Globex concurrently list callbacks through one management route
    Then each tenant receives only its own callback

  Scenario Outline: Management does not expose the tenant registry
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "<path>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404

    Examples:
      | path                |
      | /management/tenants |
      | /platform/tenants   |

  Scenario: The platform service does not expose business operations
    Given the API caller uses "platform admin" credentials
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/management/policies"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 404
