Feature: Polling schedulers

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
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,created_at)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,'PENDING',
             '2026-01-01T10:00:00Z','2026-01-01T09:00:00Z' FROM policies;
      """


  Scenario: Two workers competing for a due transaction create one durable reference
    When 2 scheduler workers poll at "2026-01-01T10:00:00Z" with batch size 10
    Then the workers queue 1 retry
    Then retry_management table column "state" = "QUEUED"
    Then retry_management table column "attempts" = "0"
    Then retry_management table column "revision" = "1"
    Then retry_management table column "due" = "null"
    Then retry_outbox table has one record
    Then retry_outbox table column "revision" = "1"

  Scenario Outline: Skip <reason> work
    Given the follow sql statements
      """
      <setup>
      """
    When 1 scheduler worker poll at "2026-01-01T10:00:00Z" with batch size 10
    Then the workers queue 0 retries
    Then retry_outbox table has 0 records
    Then retry_management table column "state" = "<state>"

    Examples:
      | reason     | setup                                                                        | state     |
      | stopped    | UPDATE schedulers SET running=false;                                         | PENDING   |
      | unassigned | UPDATE policies SET scheduler_id=null;                                       | PENDING   |
      | future     | UPDATE retry_management SET due='2026-01-01T10:00:01Z';                      | PENDING   |
      | queued     | UPDATE retry_management SET state='QUEUED', due=null;                        | QUEUED    |
      | resolved   | UPDATE transactions SET status='SUCCESS'; UPDATE retry_management SET state='RESOLVED',due=null; | RESOLVED |
      | expired    | UPDATE retry_management SET expires_at='2026-01-01T10:00:00Z';               | EXPIRED   |
      | exhausted  | UPDATE retry_management SET attempts=3;                                     | EXHAUSTED |

  Scenario Outline: Recover an execution lease only at its deadline
    Given the follow sql statements
      """
      UPDATE retry_management SET state='EXECUTING',due=null,lease_owner='old-worker',
        lease_until='<lease>',revision=4,attempts=1;
      """
    When 2 scheduler workers poll at "2026-01-01T10:00:00Z" with batch size 10
    Then the workers queue <count> retries
    Then retry_management table column "state" = "<state>"
    Then retry_management table column "revision" = "<revision>"
    Then retry_management table column "lease_owner" = "<owner>"
    Then retry_management table column "attempts" = "1"
    Then retry_outbox table has <count> records

    Examples:
      | lease                | count | state     | revision | owner      |
      | 2026-01-01T10:00:00Z | 1     | QUEUED    | 6        | null       |
      | 2026-01-01T10:00:01Z | 0     | EXECUTING | 4        | old-worker |

  Scenario: A batch of one leaves the second due transaction for another poll
    Given the follow sql statements
      """
      INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      SELECT service,grp,gen_random_uuid(),original,payload_is_json,original_context,occurred_at,status FROM transactions;
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,created_at)
      SELECT t.service,t.grp,t.id,r.policy_id,r.policy_version,r.retry_limit,r.state,r.due,r.created_at
      FROM transactions t JOIN retry_management r ON t.id<>r.id;
      """
    When 1 scheduler worker poll at "2026-01-01T10:00:00Z" with batch size 1
    Then the workers queue 1 retry
    Then retry_outbox table has one record

  Scenario: A policy edit preserves the registered retry interval and callback
    Given the follow sql statements
      """
      UPDATE retry_management SET interval_snapshot=p.retry_interval,callback_snapshot=c.endpoint
      FROM policies p JOIN callbacks c ON c.id=p.callback_id;
      UPDATE policies SET version=2,delay_seconds=90,retry_interval='{"fixed":{"intervalSeconds":90}}';
      UPDATE callbacks SET endpoint='{"http":{"url":"https://new.example.com"}}';
      """
    When 1 scheduler worker poll at "2026-01-01T10:00:00Z" with batch size 1
    Then the workers queue 1 retry
    Then retry_management table column "policy_version" = "1"
    Then retry_management table column "interval_snapshot.fixed.intervalSeconds" = "30"
    Then retry_management table column "callback_snapshot.http.url" = "https://billing.example.com"

  Scenario Outline: Respect the registered calendar at <time>
    Given the follow sql statements
      """
      UPDATE retry_management SET calendar_snapshot='{"timeZone":"UTC","weekdays":[4],"opensAt":"11:00","closesAt":"14:00"}';
      """
    When 1 scheduler worker poll at "<time>" with batch size 10
    Then the workers queue <count> <word>
    Then retry_management table column "state" = "<state>"

    Examples:
      | time                 | count | word    | state   |
      | 2026-01-01T10:00:00Z | 0     | retries | PENDING |
      | 2026-01-01T11:00:00Z | 1     | retry   | QUEUED  |
      | 2026-01-01T14:00:00Z | 0     | retries | PENDING |

  Scenario: Manual transactions do not enter the automatic outbox
    Given the follow sql statements
      """
      UPDATE retry_management SET state='MANUAL',due=null,interval_snapshot='{"manual":{}}';
      """
    When 1 scheduler worker poll at "2026-01-02T11:00:00Z" with batch size 10
    Then the workers queue 0 retries
    Then retry_management table column "state" = "MANUAL"
    Then retry_outbox table has 0 records

  Scenario: Expire a manual transaction even though no release was requested
    Given the follow sql statements
      """
      UPDATE retry_management SET state='MANUAL',due=null,interval_snapshot='{"manual":{}}',expires_at='2026-01-01T11:00:00Z';
      """
    When 1 scheduler worker poll at "2026-01-01T11:00:00Z" with batch size 10
    Then the workers queue 0 retries
    Then retry_management table column "state" = "EXPIRED"
    Then retry_outbox table has 0 records

  Scenario: Quarantine persists beyond the deadline
    Given the follow sql statements
      """
      UPDATE retry_management SET state='QUARANTINED',due=null,expires_at='2026-01-01T09:00:00Z';
      """
    When 1 scheduler worker poll at "2026-01-01T10:00:00Z" with batch size 10
    Then the workers queue 0 retries
    Then retry_management table column "state" = "QUARANTINED"
