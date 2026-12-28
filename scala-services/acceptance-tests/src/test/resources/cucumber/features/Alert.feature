Feature: Alert rule management and notification delivery

  Background:
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint) VALUES ('bb994046-3fbc-4b1b-8e8b-3599dd505633','On call','{"noop":{}}');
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
      UPDATE retry_management SET created_at='2026-01-01T09:59:00Z';
      UPDATE retry_attempts SET started_at='2026-01-01T09:59:00Z',completed_at='2026-01-01T09:59:30Z';
      """
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"

  Scenario: Create a rule with an escalation destination
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then alert_rules table has one record
    Then alert_rules table column "definition.threshold" = "1"
    Then I should get ManagementService Response body.jsonpath "$.definition.metric" = "EXHAUSTED"

  Scenario: Reject zero threshold
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":0,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then alert_rules table has 0 records

  Scenario: Reject unknown destination
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"10234046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404
    Then alert_rules table has 0 records

  Scenario: Reject orphan escalation
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633"}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then alert_rules table has 0 records

  Scenario: Reject group without service
    Given alert payload as
      """
      {"transactionGroupName":"Invoices","name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then alert_rules table has 0 records

  Scenario: Reject negative escalation
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":-1}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then alert_rules table has 0 records

  Scenario: Viewer cannot change notification routing
    Given the follow sql statements
      """
      INSERT INTO app_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
    Then alert_rules table has 0 records

  Scenario: Retrieve a saved rule
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/alerts/10234046-3fbc-4b1b-8e8b-3599dd505632"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.definition.name" = "Invoices"

  Scenario: Protect an alert destination from deletion
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/callbacks/bb994046-3fbc-4b1b-8e8b-3599dd505633"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 409

  Scenario: List observed rules
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/alerts"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.rules[0].observed" = "1"

  Scenario: Disable a firing rule and cancel outstanding delivery
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given alert payload as
      """
      {"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":false,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/alerts/10234046-3fbc-4b1b-8e8b-3599dd505632"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then alert_rules table column "opened_at" = "null"
    Then alert_events table column "status" = "CANCELLED"

  Scenario: Delete a rule while preserving its history
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/alerts/10234046-3fbc-4b1b-8e8b-3599dd505632"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then alert_rules table has 0 records
    Then alert_events table column "status" = "CANCELLED"

  Scenario: Unknown rule returns not found
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/alerts/10234046-3fbc-4b1b-8e8b-3599dd505632"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404

  Scenario: History contains only operational metadata
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/alert-events"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.events[0].message.kind" = "OPEN"
    Then the alert history excludes payloads and destinations

  Scenario: Evaluate exhaustion threshold
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "1"
    Then alert_events table has 1 records
    Then alert_events table column "kind" = "OPEN"

  Scenario: Evaluate disabled rule
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":false,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "null"
    Then alert_events table has 0 records

  Scenario: Evaluate below threshold
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":2,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "1"
    Then alert_events table has 0 records

  Scenario: Evaluate unrelated service
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"transactionServiceName":"Other","name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "0"
    Then alert_events table has 0 records

  Scenario: Evaluate unrelated group
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"transactionServiceName":"BillingService","transactionGroupName":"Other","name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "0"
    Then alert_events table has 0 records

  Scenario: Evaluate unresolved age
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"UNRESOLVED_SECONDS","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "60"
    Then alert_events table has 1 records
    Then alert_events table column "kind" = "OPEN"

  Scenario: Evaluate recent callback failure
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"CALLBACK_FAILURES_5M","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "1"
    Then alert_events table has 1 records
    Then alert_events table column "kind" = "OPEN"

  Scenario: Evaluate five minute exclusion boundary
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"CALLBACK_FAILURES_5M","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the follow sql statements
      """
      UPDATE retry_attempts SET started_at='2026-01-01T09:54:59Z',completed_at='2026-01-01T09:55:00Z';
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "0"
    Then alert_events table has 0 records

  Scenario: Evaluate eligible scheduler lag
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"OLDEST_DUE_LAG_SECONDS","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the follow sql statements
      """
      UPDATE retry_management SET attempts=0,state='PENDING',due='2026-01-01T09:59:45Z';
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "15"
    Then alert_events table has 1 records
    Then alert_events table column "kind" = "OPEN"

  Scenario: Evaluate paused group excluded from lag
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"OLDEST_DUE_LAG_SECONDS","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the follow sql statements
      """
      UPDATE retry_management SET attempts=0,state='PENDING',due='2026-01-01T09:59:45Z'; UPDATE policies SET paused=true;
      """
    When the alert evaluator runs at second 0
    Then alert_rules table column "observed" = "0"
    Then alert_events table has 0 records

  Scenario: Competing evaluators open a single incident
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    When two alert evaluators run concurrently
    Then alert_events table has one record
    Then alert_events table column "kind" = "OPEN"

  Scenario: Suppress duplicate notification before escalation
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    When the alert evaluator runs at second 59
    Then alert_events table has one record
    Then alert_rules table column "escalated_at" = "null"

  Scenario: Escalate exactly at the configured delay
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    When the alert evaluator runs at second 60
    Then alert_events table has 2 records
    Then alert_rules table column "escalated_at" = "2026-01-01T10:01:00+00:00"
    Then the most recent alert is ESCALATED for the secondary destination

  Scenario: Persistent breach escalates only once
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the alert evaluator already ran at second 60
    When the alert evaluator runs at second 120
    Then alert_events table has 2 records

  Scenario: Recovery reaches both destinations after escalation
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the alert evaluator already ran at second 60
    Given the follow sql statements
      """
      UPDATE transactions SET status='SUCCESS'; UPDATE retry_management SET state='RESOLVED';
      """
    When the alert evaluator runs at second 61
    Then alert_events table has 4 records
    Then alert_rules table column "opened_at" = "null"
    Then alert_rules table column "escalated_at" = "null"

  Scenario: Recovery before escalation notifies only the primary
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the follow sql statements
      """
      UPDATE transactions SET status='SUCCESS'; UPDATE retry_management SET state='RESOLVED';
      """
    When the alert evaluator runs at second 1
    Then alert_events table has 2 records
    Then alert_rules table column "opened_at" = "null"

  Scenario: Notification delivery success
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    When the alert transport returns success at second 0
    Then the alert transport received 1 calls for one event
    Then alert_events table column "status" = "DELIVERED"
    Then retry_attempts table has one record

  Scenario: Notification delivery backoff
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the alert transport previously returned exception at second 0
    When the alert transport returns success at second 14
    Then the alert transport received 1 calls for one event
    Then alert_events table column "status" = "PENDING"
    Then retry_attempts table has one record

  Scenario: Notification delivery retry
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the alert transport previously returned exception at second 0
    When the alert transport returns success at second 15
    Then the alert transport received 2 calls for one event
    Then alert_events table column "status" = "DELIVERED"
    Then retry_attempts table has one record

  Scenario: Notification delivery terminal failure
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the alert transport previously returned exception at second 0
    Given the alert transport previously returned failure at second 15
    When the alert transport returns failure at second 45
    Then the alert transport received 3 calls for one event
    Then alert_events table column "status" = "FAILED"
    Then retry_attempts table has one record

  Scenario: Notification delivery duplicate suppression
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the alert transport previously returned success at second 0
    When the alert transport returns success at second 30
    Then the alert transport received 1 calls for one event
    Then alert_events table column "status" = "DELIVERED"
    Then retry_attempts table has one record

  Scenario: Reclaim an abandoned delivery with its original identifier
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given an alert worker crashed after claiming the notification
    When the alert transport returns success at second 60
    Then the alert transport received 2 calls for one event
    Then alert_events table column "status" = "DELIVERED"
    Then alert_events table column "attempts" = "2"

  Scenario: Do not claim a notification while its lease is live
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given an alert worker crashed after claiming the notification
    When the alert transport returns success at second 59
    Then the alert transport received 1 calls for one event
    Then alert_events table column "status" = "SENDING"

  Scenario: A later threshold breach opens a different incident
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the follow sql statements
      """
      UPDATE retry_management SET state='RESOLVED';
      """
    Given the alert evaluator already ran at second 10
    Given the follow sql statements
      """
      UPDATE retry_management SET state='EXHAUSTED';
      """
    When the alert evaluator runs at second 20
    Then a fresh incident was opened after recovery

  Scenario: Recovery goes to the primary callback
    Given the follow sql statements
      """
      INSERT INTO alert_rules(id,definition,callback_id,escalation_id) VALUES ('10234046-3fbc-4b1b-8e8b-3599dd505632','{"name":"Invoices","metric":"EXHAUSTED","threshold":1,"enabled":true,"callbackId":"d5954046-3fbc-4b1b-8e8b-3599dd505632","escalationCallbackId":"bb994046-3fbc-4b1b-8e8b-3599dd505633","escalationAfterSeconds":60}','d5954046-3fbc-4b1b-8e8b-3599dd505632','bb994046-3fbc-4b1b-8e8b-3599dd505633');
      """
    Given the alert evaluator already ran at second 0
    Given the follow sql statements
      """
      UPDATE retry_management SET state='RESOLVED';
      """
    When the alert evaluator runs at second 10
    Then the most recent alert is RECOVERED for the primary destination
