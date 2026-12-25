CREATE TABLE policies (
 service text, grp text, version int NOT NULL, delay_seconds int NOT NULL CHECK(delay_seconds>0),
 PRIMARY KEY(service,grp)
);
CREATE TABLE transactions (
 service text, grp text, id uuid, original jsonb NOT NULL, occurred_at timestamptz NOT NULL,
 status text NOT NULL CHECK(status IN ('FAILED','SUCCESS')), succeeded_at timestamptz,
 PRIMARY KEY(service,grp,id), FOREIGN KEY(service,grp) REFERENCES policies
);
CREATE TABLE retry_management (
 service text, grp text, id uuid, policy_version int NOT NULL, attempts int NOT NULL DEFAULT 0,
 state text NOT NULL, due timestamptz, revision bigint NOT NULL DEFAULT 0,
 PRIMARY KEY(service,grp,id), FOREIGN KEY(service,grp,id) REFERENCES transactions
);
CREATE INDEX pending_due ON retry_management(service,grp,due) WHERE state='PENDING';