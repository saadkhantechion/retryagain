CREATE TABLE platform.tenants (
  tenant_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_name text NOT NULL CHECK (btrim(tenant_name) <> '' AND length(tenant_name) <= 160),
  subdomain text NOT NULL UNIQUE CHECK (
    subdomain ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
    AND subdomain NOT IN ('www','admin','app','api','auth','docs')
  ),
  schema_name text GENERATED ALWAYS AS ('tenant_' || replace(tenant_id::text, '-', '')) STORED UNIQUE,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','ACTIVE','SUSPENDED')),
  created_at timestamptz NOT NULL DEFAULT now()
);
