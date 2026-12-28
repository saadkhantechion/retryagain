Feature: Kafka transaction ingestion

  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks(name,endpoint) VALUES ('Discard','{"noop":{}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT 'BillingService','Invoices',1,60,id,3,'{"fixed":{"intervalSeconds":60}}' FROM callbacks;
      """

  Scenario: Register an opaque transaction through Kafka
    When Kafka receives "failure"
    Then Kafka records "commit"
    Then transactions table column "original" = "opaque"
    Then retry_management table column "state" = "PENDING"

  Scenario: Redelivery does not duplicate a registration
    Given a registered Kafka failure
    When Kafka receives "failure"
    Then Kafka records "commit"
    Then transactions table has one record
    Then retry_management table has one record

  Scenario: Acknowledgment resolves the existing failure
    Given a registered Kafka failure
    When Kafka receives "success"
    Then Kafka records "commit"
    Then transactions table column "status" = "SUCCESS"
    Then retry_management table column "state" = "RESOLVED"

  Scenario: A conflicting replay preserves the original payload
    Given a registered Kafka failure
    When Kafka receives "conflict"
    Then Kafka records "CONFLICT,commit"
    Then transactions table column "original" = "opaque"

  Scenario Outline: Reject <kind> before committing its offset
    When Kafka receives "<kind>"
    Then Kafka records "<reason>,commit"
    Then Kafka makes <calls> submission calls
    Then transactions table has 0 records

    Examples:
      | kind            | reason              | calls |
      | malformed       | INVALID             | 0     |
      | wrong version   | INVALID             | 0     |
      | oversized       | TOO_LARGE           | 0     |
      | tombstone       | INVALID             | 0     |
      | wrong key       | INVALID_KEY         | 0     |
      | wrong service   | FORBIDDEN           | 0     |
      | missing payload | INVALID             | 1     |
      | unknown policy  | UNKNOWN_POLICY      | 1     |
      | success         | UNKNOWN_TRANSACTION | 3     |

  Scenario Outline: Preserve offset on <outage>
    When Kafka receives "<outage>"
    Then Kafka leaves the offset uncommitted after <error>
    Then transactions table has 0 records

    Examples:
      | outage               | error                 |
      | database unavailable | StorageFailure        |
      | DLQ unavailable      | IllegalStateException |
