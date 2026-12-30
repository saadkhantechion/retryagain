Feature: EventBridge Scheduler invokes the archive Lambda
  Background:
    Given a resolved invoice with a published execution and a completed callback
    And the archive Lambda is deployed in Floci
    And ManagementService Http Request Header Content-Type = "application/json; version=1.0"

  Scenario: A scheduled invocation moves eligible delivery history
    When I create an enabled archive schedule
    Then the scheduled Lambda archives the invoice once

  Scenario: Pausing a running schedule prevents the next invocation
    Given the archive schedule has completed its first run
    When I disable the archive schedule
    Then no new archive run starts for 70 seconds

  Scenario: Resuming a disabled schedule starts archiving
    Given a disabled archive schedule
    When I enable the archive schedule
    Then the scheduled Lambda archives the invoice once

  Scenario: Create a schedule through management
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/archives/schedule"
    Given archive payload as
      """
      {"ageDays":15,"everyHours":1}
      """
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 200
    Then the scheduled Lambda archives the invoice once

  Scenario: Edit retention and interval without resuming
    Given a managed DISABLED archive schedule
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/archives/schedule"
    Given archive payload as
      """
      {"ageDays":17,"everyHours":4}
      """
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 200
    Then Floci retains the archive target and description with state DISABLED and interval 4
    Then I should get ManagementService Response body.jsonpath "$.ageDays" = "17"

  Scenario: Pause through management
    Given a managed ENABLED archive schedule
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/schedule/pause"
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 200
    Then Floci retains the archive target and description with state DISABLED and interval 2
    Then I should get ManagementService Response body.jsonpath "$.paused" = "true"

  Scenario: Resume through management
    Given a managed DISABLED archive schedule
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/schedule/resume"
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 200
    Then Floci retains the archive target and description with state ENABLED and interval 2
    Then the scheduled Lambda archives the invoice once

  Scenario: Manually invoke while paused
    Given a managed DISABLED archive schedule
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/runs"
    Given archive payload as
      """
      {"ageDays":12}
      """
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 202
    Then the manual Lambda invocation completes the accepted archive run
    Then Floci retains the archive target and description with state DISABLED and interval 2

  Scenario: Read the remote schedule
    Given a managed DISABLED archive schedule
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/archives"
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.schedule.ageDays" = "21"
    Then I should get ManagementService Response body.jsonpath "$.schedule.paused" = "true"

  Scenario: Pausing a missing schedule does not create one
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/schedule/pause"
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 404

  Scenario: Delete the schedule
    Given a managed DISABLED archive schedule
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/archives/schedule"
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 204

  Scenario: A rejected manual dispatch releases the active run
    Given the archive Lambda target is missing
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/runs"
    Given archive payload as
      """
      {"ageDays":12}
      """
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 500
    Then archive_runs table column "status" = "FAILED"
    Then retry_attempts table has one record

  Scenario: A sender cannot invoke the archive Lambda
    Given the API caller uses "sender" credentials
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/archives/runs"
    Given archive payload as
      """
      {"ageDays":12}
      """
    When I send the archive management request to Floci
    Then I should get ManagementService Http Response StatusCode = 403
    Then archive_runs table has 0 records
