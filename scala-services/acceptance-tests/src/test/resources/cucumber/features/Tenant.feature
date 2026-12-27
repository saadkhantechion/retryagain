@platform
Feature: Platform tenant registry

  Background:
    Given the API caller uses "platform admin" credentials
    Given PlatformService Http Request Header Content-Type = "application/json; version=1.0"
    Given PlatformService Http Request Header Accept = "application/json"

  Scenario: Register a pending tenant with a stable internal schema name
    Given tenant payload as
      """
      {"tenantName":"Acme Corporation","subdomain":"Acme"}
      """
    Given PlatformService Http Request Method Post
    Given PlatformService Http Request Url "/platform/tenants"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 201
    Then I should get PlatformService Response body tenantId is not null
    Then I should get PlatformService Response body createdAt is not null
    Then I should get PlatformService Response body.jsonpath "$.subdomain" = "acme"
    Then I should get PlatformService Response body.jsonpath "$.status" = "PENDING"
    Then Tenant table has one record
    Then Tenant table column "tenant_name" = "Acme Corporation"
    Then Tenant table column "subdomain" = "acme"
    Then Tenant table column "status" = "PENDING"
    Then the tenant schema name is derived from the registered UUID

  Scenario Outline: Protect the platform registry from other identities
    Given the API caller uses "<identity>" credentials
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/platform/tenants"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = <code>

    Examples:
      | identity     | code |
      | missing      | 401  |
      | sender       | 403  |
      | operator     | 403  |
      | client admin | 403  |

  Scenario: Platform permissions alone do not grant access to business data
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/policies"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario Outline: Reject invalid registrations
    Given tenant payload as
      """
      {"tenantName":"<name>","subdomain":"<label>"}
      """
    Given PlatformService Http Request Method Post
    Given PlatformService Http Request Url "/platform/tenants"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 400
    Then Tenant table has 0 records

    Examples:
      | name | label       |
      |      | acme        |
      | Acme |             |
      | Acme | -acme       |
      | Acme | acme-       |
      | Acme | acme.corp   |
      | Acme | acme_test   |
      | Acme | ADMIN       |
      | Acme | api         |
      | Acme | 0123456789012345678901234567890123456789012345678901234567890123 |

  Scenario: Two concurrent registrations cannot reserve the same subdomain
    Given tenant payload as
      """
      {"tenantName":"Acme","subdomain":"acme"}
      """
    Given PlatformService Http Request Method Post
    Given PlatformService Http Request Url "/platform/tenants"
    When two operators concurrently invoke the same PlatformService request
    Then the two operators receive status codes 201 and 409
    Then Tenant table has one record

  Scenario: Retrieve a tenant by ID
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain) VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme');
      """
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 200
    Then I should get PlatformService Response body.jsonpath "$.tenantName" = "Acme"
    Then I should get PlatformService Response body.jsonpath "$.schemaName" = "tenant_11111111111111111111111111111111"

  Scenario: Platform details report readiness after provisioning
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain)
      VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme');
      """
    Given the registered lifecycle tenant has been migrated
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 200
    Then I should get PlatformService Response body.jsonpath "$.provisioned" = "true"

  Scenario: List registrations in subdomain order
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_name,subdomain) VALUES ('Globex','globex'),('Acme','acme');
      """
    Given PlatformService Http Request Method Get
    Given PlatformService Http Request Url "/platform/tenants"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 200
    Then I should get PlatformService Response body.jsonpath "$.tenants.length()" = "2"
    Then I should get PlatformService Response body.jsonpath "$.tenants[0].subdomain" = "acme"
    Then I should get PlatformService Response body.jsonpath "$.tenants[1].subdomain" = "globex"

  Scenario: Renaming an active tenant preserves schema identity and status
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain,status) VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme','ACTIVE');
      """
    Given tenant payload as
      """
      {"tenantName":"Acme Labs","subdomain":"Acme-Labs"}
      """
    Given PlatformService Http Request Method Put
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 200
    Then Tenant table column "tenant_name" = "Acme Labs"
    Then Tenant table column "subdomain" = "acme-labs"
    Then Tenant table column "status" = "ACTIVE"
    Then Tenant table column "schema_name" = "tenant_11111111111111111111111111111111"

  Scenario: Reject a change to a reserved subdomain owned by another tenant
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain) VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme');
      INSERT INTO platform.tenants(tenant_name,subdomain) VALUES ('Globex','globex');
      """
    Given tenant payload as
      """
      {"tenantName":"Acme","subdomain":"GLOBEX"}
      """
    Given PlatformService Http Request Method Put
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 409
    Then Tenant table has 2 records

  Scenario Outline: Change tenant state from <before> using <action>
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain,status) VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme','<before>');
      """
    Given PlatformService Http Request Method Post
    Given the registered lifecycle tenant has been migrated
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111/<action>"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = <code>
    Then Tenant table column "status" = "<after>"

    Examples:
      | before    | action   | code | after     |
      | PENDING   | activate | 200  | ACTIVE    |
      | ACTIVE    | suspend  | 200  | SUSPENDED |
      | SUSPENDED | activate | 200  | ACTIVE    |
      | PENDING   | suspend  | 409  | PENDING   |
      | ACTIVE    | activate | 200  | ACTIVE    |

  Scenario Outline: Only pending registrations may be deleted
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain,status) VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme','<status>');
      """
    Given PlatformService Http Request Method Delete
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = <code>
    Then Tenant table has <count> records

    Examples:
      | status    | code | count |
      | PENDING   | 204  | 0     |
      | ACTIVE    | 409  | 1     |
      | SUSPENDED | 409  | 1     |

  Scenario Outline: Missing registration on <method>
    Given PlatformService Http Request Method <method>
    Given PlatformService Http Request Url "/platform/tenants/11111111-1111-1111-1111-111111111111"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 404

    Examples:
      | method |
      | Get    |
      | Delete |

  Scenario: Tenant writes require the supported media type version
    Given PlatformService Http Request Header Content-Type = "application/json; version=2.0"
    Given PlatformService Http Request Method Post
    Given PlatformService Http Request Url "/platform/tenants"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 415
    Then Tenant table has 0 records

  Scenario Outline: Only active tenants can be resolved by subdomain
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain,status)
      VALUES ('11111111-1111-1111-1111-111111111111','Acme','acme','<status>');
      """
    When I resolve the active tenant for "<label>"
    Then tenant resolution returns "<result>"

    Examples:
      | status    | label  | result                               |
      | ACTIVE    | ACME   | 11111111-1111-1111-1111-111111111111 |
      | ACTIVE    | globex | missing                              |
      | PENDING   | acme   | missing                              |
      | SUSPENDED | acme   | missing                              |

  Scenario: A tenant cannot be activated before provisioning
    Given the follow sql statements
      """
      INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain) VALUES ('44444444-4444-4444-4444-444444444444','New','new');
      """
    Given PlatformService Http Request Method Post
    Given PlatformService Http Request Url "/platform/tenants/44444444-4444-4444-4444-444444444444/activate"
    When I invoke PlatformService Http Request
    Then I should get PlatformService Http Response StatusCode = 409
    Then Tenant table column "status" = "PENDING"
