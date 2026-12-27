GRANT USAGE ON SCHEMA platform TO ra_app;
GRANT SELECT, UPDATE (tenant_name) ON platform.tenants TO ra_app;
SELECT format('GRANT USAGE ON SCHEMA %I TO ra_app',schema_name)
FROM platform.tenants \gexec
SELECT format('GRANT SELECT,INSERT,UPDATE,DELETE ON TABLE %I.%I TO ra_app',schemaname,tablename)
FROM pg_tables JOIN platform.tenants ON schema_name=schemaname
WHERE tablename <> 'flyway_schema_history' \gexec
SELECT format('GRANT USAGE,SELECT ON ALL SEQUENCES IN SCHEMA %I TO ra_app',schema_name)
FROM platform.tenants \gexec
SELECT format('REVOKE UPDATE,DELETE ON TABLE %I.configuration_history FROM ra_app',schema_name)
FROM platform.tenants \gexec
