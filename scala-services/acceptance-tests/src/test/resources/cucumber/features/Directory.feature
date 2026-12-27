Feature: Tenant roles
  Scenario: Administrator grants an operator role
    Given the API caller uses "tenant admin" credentials
    Given user payload as
      """
      {"subject":"staff","role":"operator","enabled":true}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/users"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then tenant_users table column "changed_by" = "test-user"
    Then tenant_users table column "role" = "operator"

  Scenario Outline: Directory authorizes each request by active membership
    Given the follow sql statements
      """
      INSERT INTO tenant_users(subject,role,enabled,changed_by) VALUES ('test-user','<role>',<enabled>,'owner');
      """
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Method <method>
    Given ManagementService Http Request Url "/management/<path>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | role     | enabled | method | path        | status |
      | viewer   | true    | Get    | callbacks   | 200    |
      | viewer   | true    | Post   | callbacks   | 403    |
      | operator | true    | Get    | users       | 403    |
      | operator | true    | Get    | api-clients | 403    |
      | admin    | true    | Get    | users       | 200    |
      | admin    | false   | Get    | callbacks   | 403    |

  Scenario: Unregistered member cannot access the tenant
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario: Viewers see read permission in the console
    Given the follow sql statements
      """
      INSERT INTO tenant_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/me"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.permissions[0]" = "read"

  @isolation
  Scenario: Membership does not follow a subject to another tenant
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      INSERT INTO tenant_users(subject,role,enabled,changed_by) VALUES ('test-user','admin',true,'owner');
      """
    Given the current tenant is "globex"
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/users"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario Outline: Reject invalid roles and self edits
    Given the API caller uses "tenant admin" credentials
    Given user payload as
      """
      {"subject":"<subject>","role":"<role>","enabled":false}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/users"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then tenant_users table has 0 records

    Examples:
      | subject   | role   |
      | test-user | viewer |
      | another   | owner  |
