Feature: Executing retry references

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
      UPDATE policies SET policy_uuid='55afeca8-2d67-4174-939a-05bafee61cf5',version=2;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,1,retry_count,'QUEUED',3 FROM policies;
      INSERT INTO retry_outbox(execution_id,retry_management_id,revision,created_at)
      SELECT 'cd822836-7745-4ce2-b005-667f5b2721ee',retry_management_id,revision,now() FROM retry_management;
      UPDATE retry_management SET interval_snapshot=p.retry_interval,callback_snapshot=c.endpoint
      FROM policies p JOIN callbacks c ON p.callback_id=c.id;
      """

  Scenario Outline: Record an HTTP attempt without resolving the business transaction
    When 1 executor receives the reference with "<response>"
    Then the callback was invoked 1 time
    Then retry_attempts table has one record
    Then retry_attempts table column "outcome" = "<outcome>"
    Then retry_attempts table column "http_status" = "<status>"
    Then retry_attempts table column "callback_type" = "http"
    Then retry_attempts table column "attempt_number" = "1"
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "lease_owner" = "null"
    Then retry_management table column "revision" = "4"
    Then Transaction table column "status" = "FAILED"
    Then the next retry is due 30 seconds after completion

    Examples:
      | response | outcome   | status |
      | HTTP 200 | DELIVERED | 200    |
      | HTTP 503 | FAILED    | 503    |
      | timeout  | TIMEOUT   | null   |
      | failure  | FAILED    | null   |

  Scenario: Concurrent copies of a reference create one attempt
    When 2 executors receive the reference with "HTTP 200"
    Then the callback was invoked 1 time
    Then retry_attempts table has one record
    Then retry_management table column "attempts" = "1"

  Scenario Outline: Use the registered <transport> snapshot and cap backoff
    Given the follow sql statements
      """
      UPDATE retry_management SET attempts=1,callback_snapshot='<endpoint>',
        interval_snapshot='{"backoff":{"initialDelaySeconds":30,"multiplier":3,"maxDelaySeconds":120}}';
      """
    When 1 executor receives the reference with "accepted"
    Then the callback was invoked 1 time
    Then retry_attempts table column "callback_type" = "<transport>"
    Then retry_attempts table column "attempt_number" = "2"
    Then the next retry is due 120 seconds after completion

    Examples:
      | transport | endpoint                                                    |
      | kafka     | {"kafka":{"clusterRef":"customer","topic":"invoices"}}      |
      | kafka | {"kafka":{"bootstrapServers":"broker:9092","topic":"invoices"}} |
      | sqs | {"sqs":{"region":"us-east-1","queueUrl":"https://sqs.us-east-1.amazonaws.com/123456789012/billing"}} |
      | sns | {"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-east-1:123456789012:billing"}} |
      | kinesis   | {"kinesis":{"region":"us-east-1","streamName":"invoices"}}  |

  Scenario Outline: Reject a reference with <reason>
    Given the follow sql statements
      """
      <setup>
      """
    When 1 executor receives the reference with "HTTP 200"
    Then the callback was invoked 0 times
    Then retry_attempts table has 0 records
    Then retry_management table column "state" = "<state>"

    Examples:
      | reason           | setup                                                                                       | state     |
      | quarantined      | UPDATE retry_management SET state='QUARANTINED',revision=4;                                  | QUARANTINED |
      | stale revision   | UPDATE retry_management SET revision=4;                                                      | QUEUED    |
      | different policy | UPDATE policies SET policy_uuid=gen_random_uuid();                                           | QUEUED    |
      | wrong version    | UPDATE retry_management SET policy_version=2;                                                | QUEUED    |
      | unknown ID       | UPDATE retry_outbox SET execution_id=gen_random_uuid();                                      | QUEUED    |
      | expired deadline | UPDATE retry_management SET expires_at=now();                                                | EXPIRED   |
      | spent limit      | UPDATE retry_management SET attempts=retry_limit;                                            | EXHAUSTED |
      | prior success    | UPDATE transactions SET status='SUCCESS'; UPDATE retry_management SET state='RESOLVED';      | RESOLVED  |
      | prior delivery   | UPDATE retry_management SET state='PENDING',due=now(),attempts=1;                             | PENDING   |

  Scenario Outline: Completion respects <event>
    Given the follow sql statements
      """
      UPDATE retry_management SET retry_limit=1;
      """
    When 1 executor receives the reference with "<event>"
    Then the callback was invoked 1 time
    Then retry_attempts table column "outcome" = "DELIVERED"
    Then retry_management table column "state" = "<state>"
    Then retry_management table column "attempts" = "<attempts>"
    Then retry_management table column "due" = "null"

    Examples:
      | event                   | state     | attempts |
      | HTTP 200                | EXHAUSTED | 1        |
      | expiry during delivery  | EXPIRED   | 1        |
      | lease lost              | EXECUTING | 0        |

  Scenario Outline: Ignore a valid execution ID with the <mismatch>
    When 1 executor receives the reference with "<mismatch>"
    Then the callback was invoked 0 times
    Then retry_attempts table has 0 records
    Then retry_management table column "state" = "QUEUED"

    Examples:
      | mismatch          |
      | wrong service     |
      | wrong group       |
      | wrong transaction |

  Scenario: Lease recovery marks interrupted history without counting a completed delivery
    Given the follow sql statements
      """
      UPDATE retry_management SET state='EXECUTING',lease_until='2026-01-01T10:00:00Z',
        lease_owner='cd822836-7745-4ce2-b005-667f5b2721ee';
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,outcome)
      SELECT execution_id,retry_management_id,1,'http','2026-01-01T09:59:00Z','STARTED' FROM retry_outbox;
      """
    When 1 scheduler worker poll at "2026-01-01T10:00:00Z" with batch size 1
    Then retry_attempts table column "outcome" = "ABANDONED"
    Then retry_management table column "attempts" = "0"
    Then retry_management table column "state" = "QUEUED"
    Then retry_outbox table has 2 records

  Scenario: Discard a no-op message and keep retrying without resolving the transaction
    Given the follow sql statements
      """
      UPDATE retry_management SET callback_snapshot='{"noop":{}}';
      """
    When 1 executor receives the reference with "noop"
    Then the callback was invoked 1 time
    Then retry_attempts table column "callback_type" = "noop"
    Then retry_attempts table column "outcome" = "DELIVERED"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "state" = "PENDING"
    Then Transaction table column "status" = "FAILED"

  Scenario: Select the second registered custom delay even if the live policy differs
    Given the follow sql statements
      """
      UPDATE retry_management SET interval_snapshot='{"sequence":{"delaysSeconds":[10,75,30]}}';
      """
    When 1 executor receives the reference with "HTTP 503"
    Then the next retry is due 75 seconds after completion

  Scenario Outline: Finish one operator-authorized attempt for <interval>
    Given the follow sql statements
      """
      UPDATE retry_management SET interval_snapshot='<interval>',retry_limit=<limit>;
      """
    When 1 executor receives the reference with "HTTP 503"
    Then the callback was invoked 1 time
    Then retry_management table column "state" = "<state>"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "due" = "null"

    Examples:
      | interval                           | limit | state     |
      | {"manual":{}}                      | 3     | MANUAL    |
      | {"manual":{}}                      | 1     | EXHAUSTED |
      | {"sequence":{"delaysSeconds":[5]}} | 1     | EXHAUSTED |

  Scenario: A reference arriving after the business window closes is deferred without an attempt
    Given the follow sql statements
      """
      UPDATE retry_management SET calendar_snapshot=jsonb_build_object('timeZone','UTC','weekdays',jsonb_build_array(1,2,3,4,5,6,7),
        'opensAt','09:00','closesAt','17:00','holidays',jsonb_build_array(to_char(now() at time zone 'UTC','YYYY-MM-DD')));
      """
    When 1 executor receives the reference with "HTTP 200"
    Then the callback was invoked 0 times
    Then retry_attempts table has 0 records
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "revision" = "4"
