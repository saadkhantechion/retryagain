Feature: Application controls completion
  Scenario: Success is terminal
    Given a new billing failure
    When the application reports success twice
    Then submitting the failure again returns resolved
  Scenario: Duplicate submission
    Given a new billing failure
    Then changing the original payload returns conflict