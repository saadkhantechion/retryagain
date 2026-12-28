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

  Scenario Outline: Select a custom delay after <completed> attempts
    When the next retry after <completed> completed attempts at "2026-01-01T10:00:00Z" uses
      """
      {"sequence":{"delaysSeconds":[5,90,20]}}
      """
    Then the next due time is "<due>"

    Examples:
      | completed | due                  |
      | 0         | 2026-01-01T10:00:05Z |
      | 1         | 2026-01-01T10:01:30Z |
      | 2         | 2026-01-01T10:00:20Z |

  Scenario Outline: Roll a retry to the next eligible time for <reason>
    When the New York business calendar adjusts "<candidate>"
    Then the next due time is "<due>"

    Examples:
      | reason           | candidate            | due                  |
      | before opening   | 2026-01-02T13:59:59Z | 2026-01-02T14:00:00Z |
      | in business hours| 2026-01-02T15:15:00Z | 2026-01-02T15:15:00Z |
      | closing boundary | 2026-01-02T22:00:00Z | 2026-01-05T14:00:00Z |
      | holiday          | 2026-01-01T15:00:00Z | 2026-01-02T14:00:00Z |
      | spring weekend   | 2026-03-06T22:01:00Z | 2026-03-09T13:00:00Z |
      | autumn weekend   | 2026-10-30T21:01:00Z | 2026-11-02T14:00:00Z |
