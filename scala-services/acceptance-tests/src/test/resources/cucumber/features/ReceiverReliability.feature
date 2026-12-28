Feature: Receiver transaction reliability

  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks (id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Delivery','{"noop":{}}');
      INSERT INTO policies (service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      SELECT service,grp,1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'{"fixed":{"intervalSeconds":30}}'
      FROM (VALUES ('BillingService','Invoices'),('BillingService','Refunds'),('Other','Invoices')) scopes(service,grp);
      """

  Scenario: Concurrent exact duplicates register once
    When the receiver accepts simultaneous copies of the invoice failure
    Then one failure is registered and seven are exact replays
    Then Transaction table has one record
    Then retry_management table has one record
    Then the scoped invoice for BillingService in Invoices is PENDING with payload original

  Scenario: Concurrent conflicting registrations keep the winning payload
    When two different invoice failures compete for first registration
    Then one failure wins and the conflicting payload is rejected
    Then Transaction table has one record
    Then retry_management table has one record

  Scenario: Success racing the first failure resolves only a visible registration
    When the receiver races the invoice failure with success
    Then the first failure race preserves the acknowledged outcome
    Then Transaction table has one record
    Then retry_management table has one record

  Scenario: Replaying a registered failure cannot undo a concurrent success
    Given a registered failure for BillingService in Invoices with payload original
    When the receiver races the invoice failure with success
    Then the registered failure replay and success both return accepted receipts
    Then the scoped invoice for BillingService in Invoices is RESOLVED with payload original
    Then Transaction table column "occurred_at" = "2026-01-01T10:01:00+00:00"
    Then retry_management table has one record

  Scenario: Concurrent acknowledgments update the revision only once
    Given a registered failure for BillingService in Invoices with payload original
    When the receiver races two invoice acknowledgments
    Then both acknowledgments resolve with one winning timestamp
    Then the scoped invoice for BillingService in Invoices is RESOLVED with payload original

  Scenario: The same UUID may register independently across services and groups
    When the receiver registers one UUID in three scopes concurrently
    Then all three scopes register independently
    Then Transaction table has 3 records
    Then retry_management table has 3 records
    Then the scoped invoice for BillingService in Invoices is PENDING with payload original
    Then the scoped invoice for BillingService in Refunds is PENDING with payload refund
    Then the scoped invoice for Other in Invoices is PENDING with payload other

  Scenario: Acknowledgment only resolves its own service and group
    Given a registered failure for BillingService in Invoices with payload original
    Given a registered failure for BillingService in Refunds with payload refund
    Given a registered failure for Other in Invoices with payload other
    When the receiver acknowledges the billing invoice
    Then the receiver returns 200 with receipt RESOLVED
    Then the scoped invoice for BillingService in Invoices is RESOLVED with payload original
    Then the scoped invoice for BillingService in Refunds is PENDING with payload refund
    Then the scoped invoice for Other in Invoices is PENDING with payload other

  Scenario: The same UUID in other scopes cannot satisfy an unknown acknowledgment
    Given a registered failure for BillingService in Refunds with payload refund
    Given a registered failure for Other in Invoices with payload other
    When the receiver acknowledges the billing invoice
    Then the only receiver response status is 404
    Then Transaction table has 2 records
    Then retry_management table has 2 records
    Then the scoped invoice for BillingService in Refunds is PENDING with payload refund
    Then the scoped invoice for Other in Invoices is PENDING with payload other

  Scenario: Pending registration survives receiver and pool replacement
    Given a registered failure for BillingService in Invoices with payload original
    When a fresh receiver replays the original invoice message
    Then the receiver returns 200 with receipt PENDING
    Then the scoped invoice for BillingService in Invoices is PENDING with payload original
    Then retry_management table has one record

  Scenario Outline: A resolved registration survives <kind> replay on a fresh receiver
    Given a registered failure for BillingService in Invoices with payload original
    Given the receiver acknowledged the invoice at minute one
    When a fresh receiver replays the <kind> invoice message
    Then the receiver returns 200 with receipt RESOLVED
    Then the scoped invoice for BillingService in Invoices is RESOLVED with payload original
    Then Transaction table column "occurred_at" = "2026-01-01T10:01:00+00:00"
    Then retry_management table has one record
    Then retry_outbox table has 0 records

    Examples:
      | kind     |
      | original |
      | success  |

  Scenario: A changed failure after restart cannot overwrite a successful transaction
    Given a registered failure for BillingService in Invoices with payload original
    Given the receiver acknowledged the invoice at minute one
    When a fresh receiver replays the changed invoice message
    Then the only receiver response status is 409
    Then the scoped invoice for BillingService in Invoices is RESOLVED with payload original
    Then Transaction table column "occurred_at" = "2026-01-01T10:01:00+00:00"
    Then retry_outbox table has 0 records
