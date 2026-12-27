Feature: Retry intervals measured from the previous completion

  Scenario: Fixed delay after several attempts
    When the next retry after 3 completed attempts at "2026-01-01T10:00:07Z" uses
      """
      {"fixed":{"intervalSeconds":60}}
      """
    Then the next due time is "2026-01-01T10:01:07Z"

  Scenario Outline: Backoff after <completed> completed attempts
    When the next retry after <completed> completed attempts at "2026-01-01T10:00:07Z" uses
      """
      {"backoff":{"initialDelaySeconds":30,"multiplier":<multiplier>,"maxDelaySeconds":120}}
      """
    Then the next due time is "<due>"

    Examples:
      | completed  | multiplier | due                  |
      | 0          | 2          | 2026-01-01T10:00:37Z |
      | 1          | 2          | 2026-01-01T10:01:07Z |
      | 2          | 2          | 2026-01-01T10:02:07Z |
      | 3          | 2          | 2026-01-01T10:02:07Z |
      | 2147483647 | 2147483647 | 2026-01-01T10:02:07Z |
