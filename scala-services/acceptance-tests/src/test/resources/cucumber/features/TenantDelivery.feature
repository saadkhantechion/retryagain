@isolation
Feature: Tenant scheduling and delivery

  Background:
    Given both tenants have the following SQL fixtures
      """
      INSERT INTO schedulers (id,name,running) VALUES ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing',true);
      INSERT INTO callbacks (id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','BillingCallback','{"http":{"url":"https://TENANT_LABEL.example.com"}}');
      INSERT INTO policies (service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,scheduler_id)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,
              '{"fixed":{"intervalSeconds":30}}','ba204ab2-a5ee-4d24-bac9-a449b2b03251');
      INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','TENANT_LABEL',false,
              '{"contractVersion":"1.0"}','2026-01-01T09:00:00Z','FAILED');
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,created_at)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,retry_count,'PENDING',
             '2026-01-01T10:00:00Z','2026-01-01T09:00:00Z' FROM policies;
      UPDATE policies SET policy_uuid='55afeca8-2d67-4174-939a-05bafee61cf5';
      UPDATE retry_management SET interval_snapshot=p.retry_interval,callback_snapshot=c.endpoint
      FROM policies p JOIN callbacks c ON p.callback_id=c.id;
      """

  Scenario: Competing replicas queue one retry per tenant
    When 2 shared scheduler replicas poll the tenant registry
    Then the workers queue 2 retries
    Then tenant "acme" has 1 records in retry_outbox
    Then tenant "globex" has 1 records in retry_outbox

  Scenario Outline: Only Globex can schedule when Acme is <reason>
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      <setup>
      """
    When 1 shared scheduler replica poll the tenant registry
    Then the workers queue 1 retry
    Then tenant "globex" has 1 records in retry_outbox

    Examples:
      | reason     | setup                                                             |
      | stopped    | UPDATE schedulers SET running=false;                               |
      | unassigned | UPDATE policies SET scheduler_id=null;                             |
      | suspended  | UPDATE platform.tenants SET status='SUSPENDED' WHERE subdomain='acme'; |

  Scenario: A dedicated scheduler stays pinned to its tenant
    When 1 acme scheduler replica poll the tenant registry
    Then the workers queue 1 retry
    Then tenant "globex" has 0 records in retry_outbox

  Scenario: Failover reclaims only the expired lease
    Given both tenants have the following SQL fixtures
      """
      UPDATE retry_management SET state='EXECUTING',due=null,lease_owner='worker',
        lease_until='2026-01-01T10:01:00Z',revision=4;
      """
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      UPDATE retry_management SET lease_until='2026-01-01T10:00:00Z';
      """
    When 2 shared scheduler replicas poll the tenant registry
    Then the workers queue 1 retry
    Then tenant "acme" has retry_management column "revision" equal to "6"
    Then tenant "globex" has retry_management column "state" equal to "EXECUTING"
    Then tenant "globex" has retry_management column "lease_owner" equal to "worker"

  Scenario Outline: Publish references with distinct tenant keys
    Given both tenants have the same queued execution
    When the <mode> relay sweeps the tenant outboxes
    Then the published references belong to "<names>"

    Examples:
      | mode   | names       |
      | shared | acme,globex |
      | acme   | acme        |

  Scenario: A suspended tenant does not publish
    Given both tenants have the same queued execution
    Given the current tenant is "acme"
    Given the selected tenant is suspended
    When the shared relay sweeps the tenant outboxes
    Then the published references belong to "globex"

  Scenario: Repeated references execute once each with distinct callback keys
    Given both tenants have the same queued execution
    When the shared executor receives references for "acme,globex,globex,acme"
    Then only the matching tenant payloads "acme,globex" were delivered
    Then tenant "acme" has 1 records in retry_attempts
    Then tenant "globex" has 1 records in retry_attempts

  Scenario: Processing Acme leaves the identical Globex execution queued
    Given both tenants have the same queued execution
    When the shared executor receives references for "acme"
    Then only the matching tenant payloads "acme" were delivered
    Then tenant "globex" has 0 records in retry_attempts
    Then tenant "globex" has retry_management column "state" equal to "QUEUED"

  Scenario Outline: Do not deliver a foreign or unknown tenant reference
    Given both tenants have the same queued execution
    When the <mode> executor receives references for "<label>"
    Then the callback was invoked 0 times
    Then tenant "globex" has 0 records in retry_attempts
    Then tenant "acme" has 0 records in retry_attempts

    Examples:
      | mode   | label   |
      | acme   | globex  |
      | shared | unknown |

  Scenario: A suspended tenant does not block a subsequent active tenant
    Given both tenants have the same queued execution
    Given the current tenant is "acme"
    Given the selected tenant is suspended
    When the shared executor receives references for "acme,globex"
    Then only the matching tenant payloads "globex" were delivered

  Scenario: Reactivation makes an outstanding published execution eligible for publication again
    Given both tenants have the same queued execution
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      UPDATE retry_outbox SET published_at=now(),publication_token=gen_random_uuid();
      """
    Given the selected tenant is suspended
    When the selected tenant resumes
    Then tenant "acme" has retry_outbox column "published_at" equal to "null"
    Then tenant "acme" has retry_outbox column "publication_token" equal to "null"

  Scenario Outline: Drop a reference with a <kind> tenant identity
    When the consumer validates a <kind> tenant reference
    Then the broker received no execution request

    Examples:
      | kind       |
      | missing    |
      | mismatched |

  Scenario: Matching execution and publication IDs cannot acknowledge another tenant's outbox
    Given both tenants have the same queued execution
    Given both tenants have the following SQL fixtures
      """
      UPDATE retry_outbox SET publication_token='88888888-8888-4888-8888-888888888888';
      """
    When Globex receives the Acme outbox acknowledgement
    Then the old acknowledgment is rejected
    Then tenant "globex" has retry_outbox column "published_at" equal to "null"

  Scenario Outline: Retention follows the configured worker scope
    Given both tenants have the following SQL fixtures
      """
      UPDATE transactions SET status='SUCCESS';
      UPDATE retry_management SET state='RESOLVED',due=null,updated_at='2026-01-01T12:00:00Z';
      """
    When the <mode> retention worker sweeps resolved records
    Then tenant "acme" has transactions column "original" equal to "null"
    Then tenant "globex" has transactions column "original" equal to "<expected>"

    Examples:
      | mode   | expected |
      | shared | null     |
      | acme   | globex   |

  Scenario: A restarted relay only republishes the tenant whose reservation expired
    Given both tenants have the same queued execution
    Given both tenants have the following SQL fixtures
      """
      UPDATE retry_outbox SET publication_token=gen_random_uuid(), available_at=now()+interval '1 day';
      """
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      UPDATE retry_outbox SET available_at=now()-interval '1 minute';
      """
    When the shared relay sweeps the tenant outboxes
    Then the published references belong to "acme"
    Then tenant "globex" has retry_outbox column "published_at" equal to "null"

  Scenario Outline: A replacement executor delivers only the unfinished tenant after replay
    Given both tenants have the same queued execution
    Given the shared relay has published both tenant references
    Given the previous executor completed deliveries for "<completed>"
    When a fresh executor replays the published references
    Then only the matching tenant payloads "<unfinished>" were delivered
    Then tenant "acme" has 1 records in retry_attempts
    Then tenant "globex" has 1 records in retry_attempts
    Then tenant "acme" has retry_management column "attempts" equal to "1"
    Then tenant "globex" has retry_management column "attempts" equal to "1"

    Examples:
      | completed | unfinished |
      | acme      | globex     |
      | globex    | acme       |

  Scenario: A fresh consumer group cannot repeat completed callbacks
    Given both tenants have the same queued execution
    Given the shared relay has published both tenant references
    Given the previous executor completed deliveries for "acme,globex"
    When a fresh executor replays the published references
    Then the callback was invoked 0 times
    Then tenant "acme" has 1 records in retry_attempts
    Then tenant "globex" has 1 records in retry_attempts
    Then tenant "acme" has retry_management column "revision" equal to "4"
    Then tenant "globex" has retry_management column "revision" equal to "4"

  Scenario: Success while offline cancels only the corresponding tenant reference
    Given both tenants have the same queued execution
    Given the shared relay has published both tenant references
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      UPDATE transactions SET status='SUCCESS';
      UPDATE retry_management SET state='RESOLVED',revision=revision+1;
      """
    When a fresh executor replays the published references
    Then only the matching tenant payloads "globex" were delivered
    Then tenant "acme" has 0 records in retry_attempts
    Then tenant "acme" has retry_management column "state" equal to "RESOLVED"
    Then tenant "globex" has 1 records in retry_attempts

  Scenario: Restarted schedulers abandon only expired claims and preserve the other tenant's live attempt
    Given both tenants have the same queued execution
    Given the shared relay has published both tenant references
    Given the previous executor stopped after claiming both references
    Given both tenants have the following SQL fixtures
      """
      UPDATE retry_management SET lease_until='2026-01-01T10:01:00Z';
      """
    Given the current tenant is "acme"
    Given the follow sql statements
      """
      UPDATE retry_management SET lease_until='2026-01-01T10:00:00Z';
      """
    When 2 shared scheduler replicas poll the tenant registry
    Then the workers queue 1 retry
    Then tenant "acme" has retry_attempts column "outcome" equal to "ABANDONED"
    Then tenant "acme" has 2 records in retry_outbox
    Then tenant "acme" has retry_management column "revision" equal to "5"
    Then tenant "globex" has retry_attempts column "outcome" equal to "STARTED"
    Then tenant "globex" has 1 records in retry_outbox
    Then tenant "globex" has retry_management column "state" equal to "EXECUTING"

  Scenario: A stale worker cannot complete another tenant's matching claim
    Given both tenants have the same queued execution
    Given the shared relay has published both tenant references
    Given the previous executor stopped after claiming both references
    When the previous Acme executor reports completion through the Globex repository
    Then tenant "globex" has retry_attempts column "outcome" equal to "STARTED"
    Then tenant "globex" has retry_management column "attempts" equal to "0"
    Then tenant "globex" has retry_management column "state" equal to "EXECUTING"
