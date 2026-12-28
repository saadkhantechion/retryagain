Feature: Scheduler retry lifecycle

  Background:
    Given the follow sql statements
      """
      INSERT INTO schedulers (id,name,running) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing',true);
      INSERT INTO callbacks (id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','BillingCallback','{"http":{"url":"https://billing.example.com"}}');
      INSERT INTO policies (service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,scheduler_id)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,
              '{"fixed":{"intervalSeconds":30}}','ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,
              '{"contractVersion":"1.0"}','2026-01-01T09:00:00Z','FAILED');
      """

  Scenario Outline: Check <initial> work with <attempts> attempts and <deadline> deadline
    Given the follow sql statements
      """
      INSERT INTO retry_management (service,grp,id,policy_id,policy_version,retry_limit,attempts,state,
                                    due,expires_at,created_at,updated_at,lease_owner,lease_until)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,<attempts>,'<initial>',
             CASE WHEN '<initial>'='PENDING' THEN timestamptz '2026-01-01T10:30:00Z' END,
             <deadline>, '2026-01-01T09:00:00Z','2026-01-01T09:00:00Z',
             CASE WHEN '<initial>'='EXECUTING' THEN 'worker' END,
             CASE WHEN '<initial>'='EXECUTING' THEN timestamptz '2026-01-01T10:05:00Z' END
      FROM policies;
      """
    When scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251" checks retry limits at "2026-01-01T10:00:00Z" with batch size 10
    Then the scheduler closes <changed> retry records
    Then retry_management table column "state" = "<result>"
    Then retry_management table column "revision" = "<changed>"
    Then retry_management table column "attempts" = "<attempts>"

    Examples:
      | initial   | attempts | deadline               | changed | result    |
      | PENDING   | 0        | null                   | 0       | PENDING   |
      | PENDING   | 2        | '2026-01-01T10:00:01Z' | 0       | PENDING   |
      | PENDING   | 1        | '2026-01-01T10:00:00Z' | 1       | EXPIRED   |
      | PENDING   | 3        | null                   | 1       | EXHAUSTED |
      | PENDING   | 3        | '2026-01-01T09:59:59Z' | 1       | EXPIRED   |
      | QUEUED    | 1        | '2026-01-01T09:59:59Z' | 1       | EXPIRED   |
      | EXECUTING | 1        | '2026-01-01T09:59:59Z' | 0       | EXECUTING |

  Scenario: A different scheduler cannot expire the assigned policy
    Given the follow sql statements
      """
      INSERT INTO retry_management (service,grp,id,policy_id,policy_version,retry_limit,state,due,expires_at)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,
             'PENDING',now(),now()+interval '1 hour' FROM policies;
      """
    When scheduler "b0ef4519-69d4-44ed-80fb-50d26985b007" checks retry limits at "2099-01-01T10:00:00Z" with batch size 10
    Then the scheduler closes 0 retry records
    Then retry_management table column "state" = "PENDING"

  Scenario Outline: Application success resolves <state> work and invalidates the previous revision
    Given the follow sql statements
      """
      INSERT INTO retry_management (service,grp,id,policy_id,policy_version,retry_limit,attempts,state,
                                    expires_at,lease_owner,lease_until,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,<attempts>,'<state>',
             '2026-01-01T10:00:00Z',
             CASE WHEN '<state>'='EXECUTING' THEN 'worker' END,
             CASE WHEN '<state>'='EXECUTING' THEN timestamptz '2026-01-01T10:05:00Z' END, 7
      FROM policies;
      """
    Given transaction payload as
      """
      {
        "contractVersion": "1.0",
        "transactionUUID": "459d4063-fbae-41d5-96cf-9b70aa90f311",
        "transactionServiceName": "BillingService",
        "transactionGroupName": "Invoices",
        "transactionTimestamp": "2026-01-01T10:01:00Z",
        "transactionStatus": "SUCCESS"
      }
      """
    Given ReceiverService Http Request Method Post
    Given ReceiverService Http Request Url "/transactions"
    Given ReceiverService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ReceiverService Http Request
    Then I should get ReceiverService Http Response StatusCode = 200
    Then Transaction table column "status" = "SUCCESS"
    Then retry_management table column "state" = "RESOLVED"
    Then retry_management table column "revision" = "8"
    Then retry_management table column "lease_owner" = "null"
    Then retry_management table column "lease_until" = "null"

    Examples:
      | state     | attempts |
      | QUEUED    | 1        |
      | EXECUTING | 1        |
      | QUARANTINED | 1      |
      | EXPIRED   | 1        |
      | EXHAUSTED | 3        |

  Scenario Outline: The scheduler leaves previously closed <state> work unchanged
    Given the follow sql statements
      """
      UPDATE transactions SET status='<status>';
      INSERT INTO retry_management (service,grp,id,policy_id,policy_version,retry_limit,attempts,state,revision,expires_at)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,<attempts>,'<state>',8,
             '2026-01-01T10:00:00Z'
      FROM policies;
      """
    When scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251" checks retry limits at "2026-01-01T10:02:00Z" with batch size 10
    Then the scheduler closes 0 retry records
    Then retry_management table column "state" = "<state>"
    Then retry_management table column "revision" = "8"
    Then retry_management table column "attempts" = "<attempts>"

    Examples:
      | state     | status  | attempts |
      | EXPIRED   | FAILED  | 1        |
      | EXHAUSTED | FAILED  | 3        |
      | RESOLVED  | SUCCESS | 1        |

  Scenario Outline: A batch of one with <remaining> expired retries left to close
    Given the follow sql statements
      """
      INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','9f074539-aaef-4152-8a55-14274adcb54b','opaque',false,
              '{"contractVersion":"1.0"}','2026-01-01T09:00:00Z','FAILED');
      INSERT INTO retry_management (service,grp,id,policy_id,policy_version,retry_limit,state,due,expires_at,created_at)
      SELECT service,grp,t.id,p.policy_id,p.version,p.retry_count,'PENDING',
             '2026-01-01T09:30:00Z','2026-01-01T10:00:00Z','2026-01-01T09:00:00Z'
      FROM policies p JOIN transactions t USING (service,grp);
      UPDATE retry_management SET state='EXPIRED', due=null, revision=1
      WHERE id IN (SELECT id FROM retry_management ORDER BY id LIMIT (2 - <remaining>));
      """
    When scheduler "ba204ab2-a5ee-4d24-bac9-a449b2b03251" checks retry limits at "2026-01-01T10:00:00Z" with batch size 1
    Then the scheduler closes <closed> retry records

    Examples:
      | remaining | closed |
      | 2         | 1      |
      | 1         | 1      |
      | 0         | 0      |
