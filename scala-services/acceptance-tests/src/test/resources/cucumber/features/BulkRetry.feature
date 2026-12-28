Feature: Bulk retry from Overview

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
              '{"contractVersion":"1.0","transactionServiceName":"BillingService","transactionGroupName":"Invoices","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionTimestamp":"2026-01-01T09:00:00Z","transactionStatus":"FAILED"}','2026-01-01T09:00:00Z','FAILED');
      UPDATE policies SET policy_uuid='55afeca8-2d67-4174-939a-05bafee61cf5',version=2;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,1,retry_count,'QUEUED',3 FROM policies;
      INSERT INTO retry_outbox(execution_id,retry_management_id,revision,created_at)
      SELECT 'cd822836-7745-4ce2-b005-667f5b2721ee',retry_management_id,revision,now() FROM retry_management;
      UPDATE retry_management SET interval_snapshot=p.retry_interval,callback_snapshot=c.endpoint
      FROM policies p JOIN callbacks c ON p.callback_id=c.id;
      UPDATE retry_outbox SET published_at=now();
      UPDATE transactions SET original_context=original_context || '{"transactionCorrelationId":"trace-42"}';
      UPDATE retry_management SET attempts=1,retry_limit=1,state='EXHAUSTED',revision=4;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
      SELECT execution_id,retry_management_id,1,'http',now(),now(),'FAILED',503 FROM retry_outbox;
      """
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"

    Given ManagementService Http Request Method Post

  Scenario: Preview a specific selection without modifying transactions
    Given ManagementService Http Request Url "/management/bulk-retries/preview"
    Given recovery payload as
      """
      {"filters":{"state":"EXHAUSTED"},"allMatching":false,"selected":[
        {"service":"BillingService","group":"Invoices","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","revision":4}
      ]}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.eligible" = "1"
    Then I should get ManagementService Response body.jsonpath "$.exhausted" = "1"
    Then retry_management table column "revision" = "4"
    Then recovery_audit table has 0 records

  Scenario: Filters use an exclusive end time and inclusive attempt bounds
    Given the follow sql statements
      """
      UPDATE transactions SET original_context=original_context || '{"transactionFailureCode":"TIMEOUT"}';
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/dashboard?failureCode=TIMEOUT&fromTime=2026-01-01T09:00:00Z&toTime=2026-01-01T09:01:00Z&minAttempts=1&maxAttempts=1"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.total" = "1"

  Scenario Outline: Exclude transactions outside <filter>
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/dashboard?<filter>"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Response body.jsonpath "$.total" = "0"

    Examples:
      | filter                                            |
      | toTime=2026-01-01T09:00:00Z                       |
      | failureCode=OTHER                                 |
      | minAttempts=2                                     |
      | dateField=attempted&fromTime=2025-01-01T00:00:00Z |

  Scenario: Grant one additional attempt and record the operator reason
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    When the worker consumes bulk generation 0
    Then bulk_retry table column "status" = "COMPLETED"
    Then bulk_retry table column "accepted" = "1"
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "retry_limit" = "2"
    Then retry_management table column "attempts" = "1"
    Then retry_management table column "revision" = "5"
    Then recovery_audit table column "actor" = "test-user"
    Then recovery_audit table column "reason" = "Service restored"
    Then retry_attempts table has one record

  Scenario: Expedite pending work without extending its budget
    Given the follow sql statements
      """
      UPDATE retry_management SET state='PENDING',due=now()+interval '1 day',retry_limit=3;
      """
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    When the worker consumes bulk generation 0
    Then bulk_retry table column "status" = "COMPLETED"
    Then bulk_retry table column "accepted" = "1"
    Then retry_management table column "retry_limit" = "3"
    Then retry_management table column "revision" = "5"

  Scenario Outline: Skip work that changed after preview when <condition>
    Given a bulk retry preview for all matching transactions
    Given the follow sql statements
      """
      <sql>
      """
    Given the bulk retry was already confirmed
    When the worker consumes bulk generation 0
    Then bulk_retry table column "status" = "COMPLETED"
    Then bulk_retry table column "accepted" = "0"
    Then recovery_audit table has 0 records

    Examples:
      | condition        | sql                                                               |
      | quarantined      | UPDATE retry_management SET state='QUARANTINED',due=null;        |
      | revision changed | UPDATE retry_management SET revision=revision+1;                  |
      | paused           | UPDATE policies SET paused=true;                                  |
      | expired          | UPDATE retry_management SET expires_at=now()-interval '1 minute'; |
      | successful       | UPDATE transactions SET status='SUCCESS';                         |

  Scenario: Reject a blank reason
    Given a bulk retry preview for all matching transactions
    Given recovery payload as
      """
      {"reason":" "}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then recovery_audit table has 0 records

  Scenario: Expired previews cannot submit work
    Given a bulk retry preview for all matching transactions
    Given the follow sql statements
      """
      UPDATE bulk_retry SET expires_at=now()-interval '1 minute';
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then recovery_audit table has 0 records

  Scenario: Preview across multiple pages
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,false,original_context,occurred_at,status
      FROM transactions CROSS JOIN generate_series(1,26);
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
      SELECT t.service,t.grp,t.id,r.policy_id,1,3,'PENDING',now(),r.interval_snapshot,r.callback_snapshot
      FROM transactions t CROSS JOIN retry_management r WHERE t.id<>r.id;
      """
    Given ManagementService Http Request Url "/management/bulk-retries/preview"
    Given recovery payload as
      """
      {"filters":{},"allMatching":true}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.matched" = "27"
    Then I should get ManagementService Response body.jsonpath "$.pending" = "26"

  Scenario: Repeating confirmation returns the same operation and leaves one notification
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then I should get ManagementService Response body.jsonpath "$.status" = "QUEUED"
    Then bulk_outbox table has one record
    Then retry_management table column "revision" = "4"
    Then recovery_audit table has 0 records

  Scenario: Transactions arriving after preview stay outside the batch
    Given a bulk retry preview for all matching transactions
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,false,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
      SELECT t.service,t.grp,t.id,r.policy_id,1,3,'PENDING',now(),r.interval_snapshot,r.callback_snapshot
      FROM transactions t CROSS JOIN retry_management r WHERE t.id<>r.id;
      """
    Given the bulk retry was already confirmed
    When the worker consumes bulk generation 0
    Then bulk_retry table column "status" = "COMPLETED"
    Then bulk_retry table column "accepted" = "1"
    Then recovery_audit table has one record

  Scenario: Viewers cannot preview a bulk retry
    Given the follow sql statements
      """
      INSERT INTO app_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Url "/management/bulk-retries/preview"
    Given recovery payload as
      """
      {"filters":{},"allMatching":true}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
    Then bulk_retry table has 0 records

  Scenario: Invalid date ranges cannot broaden the preview
    Given ManagementService Http Request Url "/management/bulk-retries/preview"
    Given recovery payload as
      """
      {"filters":{"fromTime":"2026-05-01T00:00:00Z","toTime":"2026-01-01T00:00:00Z"},"allMatching":true}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then bulk_retry table has 0 records

  Scenario: Ineligible transactions are excluded at preview
    Given the follow sql statements
      """
      UPDATE policies SET paused=true;
      """
    Given ManagementService Http Request Url "/management/bulk-retries/preview"
    Given recovery payload as
      """
      {"filters":{},"allMatching":true}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.matched" = "1"
    Then I should get ManagementService Response body.jsonpath "$.eligible" = "0"

  Scenario: Confirmation queues work without changing original retry state
    Given a bulk retry preview for all matching transactions
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then I should get ManagementService Response body operationId is not null
    Then bulk_retry table column "status" = "QUEUED"
    Then bulk_retry_items table column "outcome" = "WAITING"
    Then bulk_outbox table has one record
    Then recovery_audit table has 0 records

  Scenario: Publish an outstanding batch
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    When the worker publishes the next batch
    Then Kafka records "bulk"
    Then bulk_outbox table has one record

  Scenario: Duplicate Kafka notifications cannot grant another attempt
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the worker already processed generation 0
    When the worker consumes bulk generation 0
    Then recovery_audit table has one record
    Then retry_management table column "retry_limit" = "2"
    Then bulk_outbox table has 0 records

  Scenario Outline: Administrative <action> stops further dispatch
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the operator requests bulk <action>
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then bulk_retry table column "status" = "<state>"
    Then bulk_controls table column "actor" = "test-user"
    Then bulk_outbox table has 0 records

    Examples:
      | action | state     |
      | PAUSE  | PAUSED    |
      | CANCEL | CANCELLED |

  Scenario: A paused operation ignores a previously published batch
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the operation was paused
    When the worker consumes bulk generation 0
    Then bulk_retry table column "status" = "PAUSED"
    Then recovery_audit table has 0 records

  Scenario: Resume issues a fresh generation
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the operation was paused
    Given the operator requests bulk RESUME
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then bulk_outbox table column "generation" = "2"

  Scenario: Inspect completed item history
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the worker already processed generation 0
    Given the operator requests bulk DETAIL
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.operation.scheduled" = "1"
    Then I should get ManagementService Response body.jsonpath "$.items[0].outcome" = "SCHEDULED"

  Scenario: List confirmed operations
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the operator requests bulk LIST
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.items[0].status" = "QUEUED"

  Scenario Outline: Invalid processing limits never queue work
    Given a bulk retry preview for all matching transactions
    Given recovery payload as
      """
      {"reason":"Maintenance","batchSize":<size>,"delayMillis":<delay>}
      """
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then bulk_outbox table has 0 records

    Examples:
      | size | delay |
      | 0    | 0     |
      | 1001 | 100   |
      | 1    | -1    |
      | 100  | 60001 |

  Scenario Outline: Classify dead letters for controlled replay
    When the worker indexes an ingress rejection for <reason>
    Then dead_letters table column "status" = "<status>"

    Examples:
      | reason              | status  |
      | UNKNOWN_TRANSACTION | READY   |
      | FORBIDDEN           | BLOCKED |
      | INVALID             | BLOCKED |
      | CONFLICT            | BLOCKED |

  Scenario: Block manual replay of forbidden messages
    Given the follow sql statements
      """
      INSERT INTO dead_letters(letter_id,source,reason,status)
      VALUES('00000000-0000-4000-8000-000000000001','billing:0:1','FORBIDDEN','BLOCKED');
      """
    Given the operator requests a dead letter replay
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then dead_letters table column "status" = "BLOCKED"

  Scenario: Processing stops at the requested batch size
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,false,original_context,occurred_at,status
      FROM transactions CROSS JOIN generate_series(1,26);
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
      SELECT t.service,t.grp,t.id,r.policy_id,1,3,'PENDING',now(),r.interval_snapshot,r.callback_snapshot
      FROM transactions t CROSS JOIN retry_management r WHERE t.id<>r.id;
      """
    Given a bulk retry preview for all matching transactions
    Given recovery payload as
      """
      {"reason":"Restart service","batchSize":5,"delayMillis":60000}
      """
    Given the bulk retry was already confirmed
    When the worker consumes bulk generation 0
    Then bulk_retry table column "processed" = "5"
    Then bulk_retry table column "status" = "PROCESSING"
    Then bulk_outbox table column "generation" = "1"
    Then recovery_audit table has 5 records

  Scenario: An early notification cannot bypass throttling
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,false,original_context,occurred_at,status
      FROM transactions CROSS JOIN generate_series(1,26);
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
      SELECT t.service,t.grp,t.id,r.policy_id,1,3,'PENDING',now(),r.interval_snapshot,r.callback_snapshot
      FROM transactions t CROSS JOIN retry_management r WHERE t.id<>r.id;
      """
    Given a bulk retry preview for all matching transactions
    Given recovery payload as
      """
      {"reason":"Restart service","batchSize":5,"delayMillis":60000}
      """
    Given the bulk retry was already confirmed
    Given the worker already processed generation 0
    When the worker consumes bulk generation 1
    Then bulk_retry table column "processed" = "5"
    Then recovery_audit table has 5 records

  Scenario: Another worker resumes the next batch without repeating earlier items
    Given the follow sql statements
      """
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,false,original_context,occurred_at,status
      FROM transactions CROSS JOIN generate_series(1,26);
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
      SELECT t.service,t.grp,t.id,r.policy_id,1,3,'PENDING',now(),r.interval_snapshot,r.callback_snapshot
      FROM transactions t CROSS JOIN retry_management r WHERE t.id<>r.id;
      """
    Given a bulk retry preview for all matching transactions
    Given recovery payload as
      """
      {"reason":"Restart service","batchSize":15,"delayMillis":0}
      """
    Given the bulk retry was already confirmed
    Given the worker already processed generation 0
    When the worker consumes bulk generation 1
    Then bulk_retry table column "processed" = "27"
    Then bulk_retry table column "status" = "COMPLETED"
    Then recovery_audit table has 27 records

  Scenario: Queue an eligible letter and record the operator
    Given the follow sql statements
      """
      INSERT INTO dead_letters(letter_id,source,reason,status,body)
      VALUES('00000000-0000-4000-8000-000000000001','billing:0:1','UNKNOWN_POLICY','READY',convert_to('{}','UTF8'));
      """
    Given the operator requests a dead letter replay
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then dead_letters table column "status" = "QUEUED"
    Then dead_letters table column "replayed_by" = "test-user"
    Then dead_letters table column "replay_reason" = "Fixed registration"

  Scenario: Send malformed requests to the bulk dead letter topic
    When the worker receives an invalid bulk reference
    Then Kafka records "bulk.dlq"
    Then recovery_audit table has 0 records

  Scenario: A failed batch leaves a durable dead-letter notification
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the worker exhausted processing retries
    When the worker publishes the next batch
    Then Kafka records "bulk.dlq"
    Then bulk_outbox table column "failed" = "true"
    Then bulk_retry table column "status" = "FAILED"

  Scenario: A failed batch can be inspected in dead letters
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the worker exhausted processing retries
    When the worker indexes the failed batch
    Then dead_letters table column "status" = "READY"
    Then bulk_outbox table has 0 records

  Scenario: Requeue a failed operation with a new generation
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the worker exhausted processing retries
    Given the failed batch is available for replay
    Given the operator requests a dead letter replay
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 202
    Then bulk_outbox table column "generation" = "2"
    Then bulk_retry table column "status" = "QUEUED"
    Then dead_letters table column "status" = "REQUEUED"

  Scenario: A redelivered dead letter is indexed once
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the worker exhausted processing retries
    Given the failed batch is available for replay
    When the worker indexes the failed batch
    Then dead_letters table has one record
    Then dead_letters table column "status" = "READY"

  Scenario: Replay to the original authorized service
    Given the follow sql statements
      """
      INSERT INTO dead_letters(source,reason,status,topic,record_key,body,next_send)
      VALUES ('billing:0:44','UNKNOWN_TRANSACTION','QUEUED','billing',
        'BillingService/Invoices/459d4063-fbae-41d5-96cf-9b70aa90f311',
        convert_to('{"transactionServiceName":"BillingService","transactionGroupName":"Invoices","contractVersion":"1.0",
        "transactionTimestamp":"2026-01-01T00:00:00Z","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionStatus":"SUCCESS"}','UTF8'),now());
      """
    When the worker republishes an approved letter
    Then Kafka records "billing"
    Then dead_letters table column "status" = "REPUBLISHED"
    Then dead_letters table column "body" = "null"

  Scenario: Remove expired replay payloads while retaining metadata
    Given the follow sql statements
      """
      INSERT INTO dead_letters(source,reason,status,received_at,body)
      VALUES('billing:0:44','UNKNOWN_POLICY','READY',now()-interval '25 hours',convert_to('payload','UTF8'));
      """
    When the worker purges expired replay payloads
    Then dead_letters table column "status" = "EXPIRED"
    Then dead_letters table column "body" = "null"

  Scenario: Viewers cannot reprocess a dead letter
    Given the follow sql statements
      """
      INSERT INTO app_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given the operator requests a dead letter replay
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403

  Scenario: Reject a control based on an outdated operation revision
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    Given the operation was paused
    Given the operator requests bulk CANCEL
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409
    Then bulk_retry table column "status" = "PAUSED"

  Scenario: Release a manual attempt through a confirmed bulk operation
    Given the follow sql statements
      """
      UPDATE retry_management SET state='MANUAL',interval_snapshot='{"manual":{}}',retry_limit=3;
      """
    Given a bulk retry preview for all matching transactions
    Given the bulk retry was already confirmed
    When the worker consumes bulk generation 0
    Then retry_management table column "state" = "PENDING"
    Then retry_management table column "retry_limit" = "3"
    Then recovery_audit table has one record
