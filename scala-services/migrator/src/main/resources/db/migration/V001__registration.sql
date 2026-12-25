CREATE TABLE callbacks (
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

CREATE TABLE policies (
  policy_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  version int NOT NULL,
  delay_seconds int NOT NULL CHECK (delay_seconds > 0),
  callback_id uuid REFERENCES callbacks(id) ON DELETE RESTRICT,
  retry_count integer NOT NULL CHECK (retry_count > 0),
  retry_interval jsonb NOT NULL,
  UNIQUE (service, grp),
  CONSTRAINT interval_matches_first_delay CHECK ((
    retry_interval = jsonb_build_object('fixed',jsonb_build_object('intervalSeconds',delay_seconds))
    OR (retry_interval = jsonb_build_object('backoff', retry_interval->'backoff')
        AND retry_interval #> '{backoff,initialDelaySeconds}' = to_jsonb(delay_seconds)
        AND (retry_interval #>> '{backoff,multiplier}')::integer > 1
        AND (retry_interval #>> '{backoff,maxDelaySeconds}')::integer >= delay_seconds)
  ) IS TRUE)
);
CREATE INDEX policies_by_callback ON policies(callback_id);

-- id is the sender's transaction UUID, unique only within a service and group.
CREATE TABLE transactions (
  transaction_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  service text NOT NULL,
  grp text NOT NULL,
  id uuid NOT NULL,
  original jsonb NOT NULL,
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
  policy_version int NOT NULL,
  attempts int NOT NULL DEFAULT 0,
  state text NOT NULL,
  due timestamptz,
  revision bigint NOT NULL DEFAULT 0,
  UNIQUE (service, grp, id),
  FOREIGN KEY (service, grp, id) REFERENCES transactions(service, grp, id)
);
CREATE INDEX pending_due ON retry_management(service,grp,due) WHERE state='PENDING';

-- Only seed the demo policy on a fresh local install.
INSERT INTO policies(service, grp, version, delay_seconds, retry_count, retry_interval)
SELECT 'BillingService', 'InvoiceGeneration', 1, 60, 1, '{"fixed":{"intervalSeconds":60}}'::jsonb
WHERE '${includeDemo}' = 'true';
