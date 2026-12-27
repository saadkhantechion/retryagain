CREATE TABLE callbacks (
  callback_version integer NOT NULL DEFAULT 1,
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (btrim(name) <> ''),
  endpoint jsonb NOT NULL,
  callback_type text GENERATED ALWAYS AS (
    CASE WHEN endpoint ? 'http' THEN 'http'
         WHEN endpoint ? 'kinesis' THEN 'kinesis'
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

CREATE TABLE policies (
  policy_uuid uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  scheduler_id uuid REFERENCES schedulers(id) ON DELETE SET NULL,
  policy_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  version int NOT NULL,
  delay_seconds int NOT NULL CHECK (delay_seconds > 0),
  callback_id uuid NOT NULL REFERENCES callbacks(id) ON DELETE RESTRICT,
  retry_count integer NOT NULL CHECK (retry_count > 0),
  retry_interval jsonb NOT NULL,
  retry_expiry_seconds integer CHECK (retry_expiry_seconds > 0),
  UNIQUE (policy_id, service, grp),
  UNIQUE (service, grp),
  CONSTRAINT interval_matches_first_delay CHECK ((
    retry_interval = jsonb_build_object('fixed',jsonb_build_object('intervalSeconds',delay_seconds))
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
  callback_snapshot jsonb,
  callback_id_snapshot uuid,
  callback_version integer,
  retry_limit integer NOT NULL CHECK (retry_limit > 0),
  attempts int NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND retry_limit),
  state text NOT NULL CHECK (state IN ('PENDING','QUEUED','EXECUTING','RESOLVED','EXPIRED','EXHAUSTED')),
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
  WHERE state IN ('PENDING','QUEUED') AND expires_at IS NOT NULL;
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
  callback_type text NOT NULL CHECK (callback_type IN ('http','kinesis','kafka')),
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
  action text NOT NULL CHECK (action IN ('PAUSE','RESUME','REPLAY')),
  actor text NOT NULL CHECK (btrim(actor) <> ''),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK ((action='REPLAY') = (id IS NOT NULL) AND (id IS NULL) = (revision IS NULL))
);
CREATE INDEX recovery_audit_by_group ON recovery_audit(service,grp,audit_id DESC);

-- One recurring schedule and at most one unfinished job per tenant schema.
CREATE TABLE archive_schedule (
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
        'retryInterval',NEW.retry_interval,'retryExpirySeconds',NEW.retry_expiry_seconds,'callbackId',NEW.callback_id)));
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER callback_history AFTER INSERT OR UPDATE ON callbacks FOR EACH ROW EXECUTE FUNCTION record_configuration();
CREATE TRIGGER policy_history AFTER INSERT OR UPDATE ON policies FOR EACH ROW EXECUTE FUNCTION record_configuration();

CREATE TABLE tenant_users (
  subject text PRIMARY KEY,
  role text NOT NULL CHECK(role IN ('admin','operator','viewer')),
  enabled boolean NOT NULL,
  changed_by text NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now()
);
