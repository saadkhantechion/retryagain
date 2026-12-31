CREATE TABLE callbacks (
  callback_version integer NOT NULL DEFAULT 1,
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (btrim(name) <> ''),
  endpoint jsonb NOT NULL,
  callback_type text GENERATED ALWAYS AS (
    CASE WHEN endpoint -> 'noop' = '{}'::jsonb THEN 'noop' WHEN endpoint ? 'http' THEN 'http'
         WHEN endpoint ? 'kinesis' THEN 'kinesis'
         WHEN endpoint ? 'sqs' THEN 'sqs'
         WHEN endpoint ? 'sns' THEN 'sns'
         WHEN endpoint ? 'kafka' THEN 'kafka' END
  ) STORED NOT NULL,
  CHECK (jsonb_typeof(endpoint) = 'object'
    AND endpoint = jsonb_build_object(callback_type, endpoint -> callback_type)
    AND jsonb_typeof(endpoint -> callback_type) = 'object')
);
CREATE INDEX callbacks_by_type ON callbacks(callback_type);

CREATE TABLE schedulers (
  running boolean NOT NULL DEFAULT false,
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE CHECK (btrim(name) <> '')
);

-- Snapshots are evaluated in local wall time. Both ends use the same zone on each date.
CREATE FUNCTION retry_open_at(candidate timestamptz, cal jsonb) RETURNS timestamptz
LANGUAGE plpgsql STABLE AS $$
DECLARE
  zone_name text := cal->>'timeZone';
  local_day date;
  opening timestamptz;
  wall_time timestamp;
  opens time := (cal->>'opensAt')::time;
  closes time := (cal->>'closesAt')::time;
BEGIN
  IF cal IS NULL OR candidate IS NULL THEN RETURN candidate; END IF;
  wall_time := candidate AT TIME ZONE zone_name;
  local_day := wall_time::date;
  -- Bound the search even for malformed snapshots. Each holiday can consume a week.
  FOR offset_days IN 0..(14 + 7 * coalesce(jsonb_array_length(cal->'holidays'),0)) LOOP
    IF cal->'weekdays' @> to_jsonb(extract(isodow from local_day)::int)
       AND NOT coalesce(cal->'holidays' ? to_char(local_day,'YYYY-MM-DD'),false) THEN
      IF offset_days = 0 AND wall_time::time >= opens AND wall_time::time < closes THEN
        RETURN candidate;
      END IF;
      opening := (local_day + opens) AT TIME ZONE zone_name;
      -- A spring-forward gap can make the requested opening nonexistent.
      IF (opening AT TIME ZONE zone_name) <> local_day + opens THEN
        SELECT min(t) INTO opening FROM generate_series(opening - interval '1 day',opening,interval '1 minute') t
        WHERE (t AT TIME ZONE zone_name) >= local_day + opens AND (t AT TIME ZONE zone_name) < local_day + closes;
      END IF;
      IF opening > candidate THEN RETURN opening; END IF;
    END IF;
    local_day := local_day + 1;
  END LOOP;
  RAISE EXCEPTION 'No eligible business window';
END $$;

CREATE TABLE policies (
  policy_uuid uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  scheduler_id uuid REFERENCES schedulers(id) ON DELETE SET NULL,
  policy_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  version int NOT NULL,
  delay_seconds int CHECK (delay_seconds > 0),
  business_calendar jsonb,
  callback_id uuid NOT NULL REFERENCES callbacks(id) ON DELETE RESTRICT,
  retry_count integer NOT NULL CHECK (retry_count > 0),
  retry_interval jsonb NOT NULL,
  retry_expiry_seconds integer CHECK (retry_expiry_seconds > 0),
  UNIQUE (policy_id, service, grp),
  UNIQUE (service, grp),
  CONSTRAINT interval_matches_first_delay CHECK ((
    (retry_interval = '{"manual":{}}'::jsonb AND delay_seconds IS NULL)
    OR (retry_interval = jsonb_build_object('sequence', retry_interval->'sequence')
        AND jsonb_array_length(retry_interval #> '{sequence,delaysSeconds}') = retry_count
        AND retry_interval #> '{sequence,delaysSeconds,0}' = to_jsonb(delay_seconds))
    OR (retry_interval = jsonb_build_object('fixed',jsonb_build_object('intervalSeconds',delay_seconds)) AND delay_seconds IS NOT NULL)
    OR (retry_interval = jsonb_build_object('backoff', retry_interval->'backoff')
        AND retry_interval #> '{backoff,initialDelaySeconds}' = to_jsonb(delay_seconds)
        AND (retry_interval #>> '{backoff,multiplier}')::integer > 1
        AND (retry_interval #>> '{backoff,maxDelaySeconds}')::integer >= delay_seconds)
  ) IS TRUE)
);
CREATE INDEX policies_by_scheduler ON policies(scheduler_id);
CREATE INDEX policies_by_callback ON policies(callback_id);

-- id is the sender's transaction UUID, unique only within a service and group.
CREATE TABLE transactions (
  transaction_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  id uuid NOT NULL,
  -- Strings are stored unquoted. Keep native JSON distinct from JSON-looking text.
  original text,
  redacted_at timestamptz,
  CHECK ((original IS NULL) = (redacted_at IS NOT NULL)),
  payload_is_json boolean NOT NULL,
  -- Preserve the initial timestamp, status and extensions for replays after acknowledgment.
  original_context jsonb NOT NULL,
  contract_version text GENERATED ALWAYS AS (original_context ->> 'contractVersion') STORED NOT NULL,
  correlation_id text GENERATED ALWAYS AS (original_context ->> 'transactionCorrelationId') STORED,
  failure_code text GENERATED ALWAYS AS (original_context ->> 'transactionFailureCode') STORED,
  failure_message text GENERATED ALWAYS AS (original_context ->> 'transactionFailureMessage') STORED,
  metadata jsonb GENERATED ALWAYS AS (NULLIF(original_context -> 'transactionMetadata', 'null'::jsonb)) STORED,
  CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object'),
  occurred_at timestamptz NOT NULL,
  status text NOT NULL CHECK (status IN ('FAILED','SUCCESS')),
  UNIQUE (service, grp, id),
  FOREIGN KEY (service, grp) REFERENCES policies(service, grp)
);

CREATE TABLE retry_management (
  retry_management_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  id uuid NOT NULL,
  policy_id bigint NOT NULL,
  policy_version int NOT NULL CHECK (policy_version > 0),
  interval_snapshot jsonb,
  calendar_snapshot jsonb,
  callback_snapshot jsonb,
  callback_id_snapshot uuid,
  callback_version integer,
  retry_limit integer NOT NULL CHECK (retry_limit > 0),
  attempts int NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND retry_limit),
  state text NOT NULL CHECK (state IN ('MANUAL','PENDING','QUEUED','EXECUTING','QUARANTINED','RESOLVED','EXPIRED','EXHAUSTED')),
  due timestamptz,
  expires_at timestamptz,
  last_attempt_at timestamptz,
  lease_owner text,
  lease_until timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
  CHECK ((state = 'PENDING') = (due IS NOT NULL)),
  CHECK (state <> 'EXHAUSTED' OR attempts = retry_limit),
  CHECK (state <> 'EXPIRED' OR expires_at IS NOT NULL),
  CHECK ((lease_owner IS NULL) = (lease_until IS NULL)),
  CHECK ((state = 'EXECUTING') = (lease_owner IS NOT NULL)),
  FOREIGN KEY (policy_id, service, grp) REFERENCES policies(policy_id, service, grp),
  UNIQUE (service, grp, id),
  FOREIGN KEY (service, grp, id) REFERENCES transactions(service, grp, id)
);
CREATE INDEX pending_due ON retry_management(service,grp,due) WHERE state='PENDING';
CREATE INDEX retry_expiry ON retry_management(policy_id, expires_at)
  WHERE state IN ('MANUAL','PENDING','QUEUED') AND expires_at IS NOT NULL;
CREATE INDEX retry_lease ON retry_management(lease_until) WHERE state='EXECUTING';
CREATE INDEX retry_exhaustion ON retry_management(policy_id)
  WHERE state='PENDING' AND attempts >= retry_limit;

CREATE INDEX retry_due_by_policy ON retry_management(policy_id,due,retry_management_id) WHERE state='PENDING';

-- Durable boundary between claims and the MS06 publisher. No customer payload.
CREATE TABLE retry_outbox (
  execution_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retry_management_id bigint NOT NULL REFERENCES retry_management(retry_management_id),
  revision bigint NOT NULL,
  created_at timestamptz NOT NULL,
  published_at timestamptz,
  publication_token uuid,
  available_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (retry_management_id,revision)
);
CREATE INDEX retry_outbox_pending ON retry_outbox(created_at) WHERE published_at IS NULL;

CREATE TABLE retry_attempts (
  execution_id uuid PRIMARY KEY REFERENCES retry_outbox(execution_id),
  retry_management_id bigint NOT NULL REFERENCES retry_management(retry_management_id),
  attempt_number int NOT NULL CHECK (attempt_number > 0),
  callback_type text NOT NULL CHECK (callback_type IN ('http','kinesis','kafka','noop','sqs','sns')),
  started_at timestamptz NOT NULL,
  completed_at timestamptz,
  outcome text NOT NULL CHECK (outcome IN ('STARTED','DELIVERED','FAILED','TIMEOUT','ABANDONED')),
  http_status integer,
  CHECK ((outcome='STARTED') = (completed_at IS NULL))
);
CREATE INDEX retry_attempt_history ON retry_attempts(retry_management_id,started_at);
CREATE INDEX retention_candidates ON retry_management(updated_at,retry_management_id) WHERE state='RESOLVED';

ALTER TABLE policies ADD COLUMN paused boolean NOT NULL DEFAULT false;
CREATE INDEX transaction_correlation ON transactions(service,grp,correlation_id,transaction_id)
  WHERE correlation_id IS NOT NULL;

CREATE TABLE recovery_audit (
  audit_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  id uuid,
  revision bigint,
  action text NOT NULL CHECK (action IN ('PAUSE','RESUME','REPLAY','QUARANTINE','RELEASE','OVERRIDE_EXPIRY')),
  actor text NOT NULL CHECK (btrim(actor) <> ''),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK ((action NOT IN ('PAUSE','RESUME')) = (id IS NOT NULL) AND (id IS NULL) = (revision IS NULL))
);
CREATE INDEX recovery_audit_by_group ON recovery_audit(service,grp,audit_id DESC);

-- One recurring schedule and at most one unfinished job per installation.
CREATE TABLE archive_schedule (
  paused boolean NOT NULL DEFAULT false,
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  age_days integer NOT NULL CHECK (age_days BETWEEN 1 AND 36500),
  every_hours integer NOT NULL CHECK (every_hours BETWEEN 1 AND 8760),
  next_run timestamptz NOT NULL,
  actor text NOT NULL
);

CREATE TABLE archive_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  origin text NOT NULL CHECK (origin IN ('MANUAL','SCHEDULED')),
  actor text NOT NULL,
  status text NOT NULL DEFAULT 'QUEUED' CHECK (status IN ('QUEUED','RUNNING','COMPLETED','FAILED')),
  requested_at timestamptz NOT NULL DEFAULT now(),
  cutoff timestamptz NOT NULL,
  archived bigint NOT NULL DEFAULT 0,
  attempts bigint NOT NULL DEFAULT 0,
  publications bigint NOT NULL DEFAULT 0,
  finished_at timestamptz,
  failure text,
  CHECK ((status IN ('COMPLETED','FAILED')) = (finished_at IS NOT NULL)),
  CHECK ((status='FAILED') = (failure IS NOT NULL))
);
CREATE UNIQUE INDEX archive_active ON archive_runs ((true)) WHERE status IN ('QUEUED','RUNNING');
CREATE INDEX archive_recent ON archive_runs(requested_at DESC);

CREATE TABLE archive_entries (
  retry_management_id bigint PRIMARY KEY REFERENCES retry_management(retry_management_id),
  run_id uuid NOT NULL REFERENCES archive_runs(id),
  archived_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX archive_by_run ON archive_entries(run_id);
CREATE TABLE archived_outbox (
  LIKE retry_outbox INCLUDING CONSTRAINTS INCLUDING INDEXES,
  FOREIGN KEY (retry_management_id) REFERENCES archive_entries(retry_management_id),
  CHECK (published_at IS NOT NULL)
);
CREATE TABLE archived_attempts (
  LIKE retry_attempts INCLUDING CONSTRAINTS INCLUDING INDEXES,
  FOREIGN KEY (execution_id) REFERENCES archived_outbox(execution_id),
  FOREIGN KEY (retry_management_id) REFERENCES archive_entries(retry_management_id),
  CHECK (completed_at IS NOT NULL)
);

CREATE TABLE configuration_history (
  revision_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kind text NOT NULL,
  entity_id uuid NOT NULL,
  service text,
  grp text,
  version integer NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  definition jsonb NOT NULL,
  UNIQUE(kind,entity_id,version)
);
CREATE INDEX history_by_policy ON configuration_history(service,grp,revision_id);

CREATE FUNCTION bump_callback() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.callback_version := OLD.callback_version + ((OLD.name,OLD.endpoint) IS DISTINCT FROM (NEW.name,NEW.endpoint))::integer;
  RETURN NEW;
END $$;
CREATE TRIGGER callback_versioning BEFORE UPDATE ON callbacks FOR EACH ROW EXECUTE FUNCTION bump_callback();

CREATE FUNCTION record_configuration() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_TABLE_NAME = 'callbacks' THEN
    IF TG_OP = 'INSERT' OR OLD.callback_version <> NEW.callback_version THEN
      INSERT INTO configuration_history(kind,entity_id,version,definition)
      VALUES ('callback',NEW.id,NEW.callback_version,jsonb_build_object('name',NEW.name,'endpoint',NEW.endpoint));
    END IF;
  ELSE
    IF TG_OP = 'INSERT' OR OLD.version <> NEW.version OR OLD.policy_uuid <> NEW.policy_uuid THEN
      INSERT INTO configuration_history(kind,entity_id,service,grp,version,definition)
      VALUES ('policy',NEW.policy_uuid,NEW.service,NEW.grp,NEW.version,jsonb_strip_nulls(jsonb_build_object(
        'transactionServiceName',NEW.service,'transactionGroupName',NEW.grp,'retryCount',NEW.retry_count,
        'businessCalendar',NEW.business_calendar,'retryInterval',NEW.retry_interval,'retryExpirySeconds',NEW.retry_expiry_seconds,'callbackId',NEW.callback_id)));
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER callback_history AFTER INSERT OR UPDATE ON callbacks FOR EACH ROW EXECUTE FUNCTION record_configuration();
CREATE TRIGGER policy_history AFTER INSERT OR UPDATE ON policies FOR EACH ROW EXECUTE FUNCTION record_configuration();

CREATE TABLE app_users (
  subject text PRIMARY KEY,
  role text NOT NULL CHECK(role IN ('admin','operator','viewer')),
  enabled boolean NOT NULL,
  changed_by text NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE bulk_retry (
  bulk_retry_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  preview_id uuid NOT NULL UNIQUE,
  actor text NOT NULL,
  filters jsonb NOT NULL,
  matched bigint NOT NULL,
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '10 minutes'),
  reason text,
  accepted bigint NOT NULL DEFAULT 0,
  confirmed_at timestamptz,
  status text NOT NULL DEFAULT 'PREVIEW' CHECK(status IN ('PREVIEW','QUEUED','PROCESSING','PAUSED','CANCELLED','COMPLETED','FAILED')),
  eligible bigint NOT NULL DEFAULT 0,
  processed bigint NOT NULL DEFAULT 0,
  batch_size int NOT NULL DEFAULT 500 CHECK(batch_size BETWEEN 1 AND 1000),
  delay_ms int NOT NULL DEFAULT 250 CHECK(delay_ms BETWEEN 0 AND 60000),
  revision bigint NOT NULL DEFAULT 0,
  control_revision bigint NOT NULL DEFAULT 0,
  CHECK(0 <= accepted AND accepted <= processed AND processed <= eligible AND eligible <= matched)
);
CREATE INDEX bulk_retry_expiration ON bulk_retry(expires_at) WHERE confirmed_at IS NULL;
ALTER TABLE recovery_audit ADD COLUMN bulk_retry_id bigint REFERENCES bulk_retry;

CREATE TABLE bulk_retry_items (
  bulk_retry_id bigint NOT NULL REFERENCES bulk_retry ON DELETE CASCADE,
  rid bigint NOT NULL,
  revision bigint NOT NULL,
  state text NOT NULL,
  service text NOT NULL,
  grp text NOT NULL,
  id uuid NOT NULL,
  outcome text NOT NULL DEFAULT 'WAITING' CHECK(outcome IN ('WAITING','SCHEDULED','SKIPPED')),
  PRIMARY KEY(bulk_retry_id,rid)
);
CREATE INDEX bulk_waiting ON bulk_retry_items(bulk_retry_id,rid) WHERE outcome='WAITING';
CREATE TABLE bulk_outbox (
  operation_id uuid PRIMARY KEY REFERENCES bulk_retry(preview_id),
  generation bigint NOT NULL,
  due timestamptz NOT NULL DEFAULT now(),
  next_send timestamptz NOT NULL DEFAULT now(),
  failed boolean NOT NULL DEFAULT false
);
CREATE INDEX bulk_ready ON bulk_outbox(next_send);
CREATE TABLE bulk_controls (
  control_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  operation_id uuid NOT NULL REFERENCES bulk_retry(preview_id),
  actor text NOT NULL,
  command text NOT NULL,
  reason text NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE dead_letters (
  letter_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source text NOT NULL UNIQUE,
  reason text NOT NULL,
  status text NOT NULL CHECK(status IN ('BLOCKED','READY','QUEUED','REQUEUED','REPUBLISHED','EXPIRED')),
  received_at timestamptz NOT NULL DEFAULT now(),
  operation_id uuid,
  generation bigint,
  topic text,
  record_key text,
  body bytea,
  replayed_by text,
  replay_reason text,
  next_send timestamptz
);
CREATE INDEX dead_letters_recent ON dead_letters(received_at DESC,letter_id);
CREATE INDEX dead_letters_pending ON dead_letters(next_send) WHERE status='QUEUED';

-- MS30: alert rules and durable notification history.
CREATE TABLE alert_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  definition jsonb NOT NULL,
  callback_id uuid NOT NULL REFERENCES callbacks(id),
  escalation_id uuid REFERENCES callbacks(id),
  incident_id uuid,
  opened_at timestamptz,
  escalated_at timestamptz,
  checked_at timestamptz,
  observed bigint,
  CHECK ((incident_id IS NULL) = (opened_at IS NULL)),
  CHECK (escalated_at IS NULL OR opened_at IS NOT NULL)
);
CREATE INDEX alert_rules_check ON alert_rules(checked_at NULLS FIRST, id);
CREATE INDEX alert_rules_primary ON alert_rules(callback_id);
CREATE INDEX alert_rules_secondary ON alert_rules(escalation_id);

CREATE TABLE alert_events (
  event_id uuid PRIMARY KEY,
  rule_id uuid NOT NULL,
  incident_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('OPEN','ESCALATED','RECOVERED')),
  destination_id uuid NOT NULL,
  endpoint jsonb NOT NULL,
  message jsonb NOT NULL,
  created_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','SENDING','DELIVERED','FAILED','CANCELLED')),
  attempts integer NOT NULL DEFAULT 0,
  available_at timestamptz NOT NULL,
  UNIQUE(incident_id,kind,destination_id)
);
CREATE INDEX alert_delivery ON alert_events(available_at,event_id) WHERE status IN ('PENDING','SENDING');
CREATE INDEX alert_history ON alert_events(created_at DESC,event_id);
CREATE INDEX alert_rule_events ON alert_events(rule_id, destination_id,created_at);

-- Level 1 purge extension
ALTER TABLE archive_runs ADD COLUMN operation text NOT NULL DEFAULT 'ARCHIVE'
  CHECK (operation IN ('ARCHIVE','PURGE')),
  ADD COLUMN retention_days integer CHECK (retention_days BETWEEN 1 AND 36500),
  ADD CONSTRAINT purge_retention CHECK (operation <> 'PURGE' OR retention_days IS NOT NULL);
ALTER TABLE archive_entries ADD COLUMN purged_at timestamptz,
  ADD COLUMN purge_run_id uuid REFERENCES archive_runs(id),
  ADD CONSTRAINT purge_marker CHECK ((purged_at IS NULL) = (purge_run_id IS NULL));
CREATE INDEX archive_purge_candidates ON archive_entries(archived_at,retry_management_id) WHERE purged_at IS NULL;
CREATE TABLE purge_policy (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  retention_days integer NOT NULL DEFAULT 180 CHECK (retention_days BETWEEN 1 AND 36500),
  enabled boolean NOT NULL DEFAULT false,
  revision uuid NOT NULL DEFAULT gen_random_uuid(),
  actor text NOT NULL DEFAULT 'installation',
  next_run timestamptz
);
INSERT INTO purge_policy DEFAULT VALUES;
