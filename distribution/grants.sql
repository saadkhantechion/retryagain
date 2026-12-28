GRANT USAGE ON SCHEMA retryagain TO ra_app;
SELECT format('GRANT SELECT,INSERT,UPDATE,DELETE ON TABLE retryagain.%I TO ra_app',tablename)
FROM pg_tables WHERE schemaname='retryagain' AND tablename <> 'flyway_schema_history' \gexec
GRANT USAGE,SELECT ON ALL SEQUENCES IN SCHEMA retryagain TO ra_app;
REVOKE UPDATE,DELETE ON TABLE retryagain.configuration_history FROM ra_app;
