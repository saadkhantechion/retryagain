\getenv app APP_PASSWORD
\getenv migrator MIGRATION_PASSWORD
CREATE ROLE ra_app LOGIN PASSWORD :'app';
CREATE ROLE ra_migrator LOGIN PASSWORD :'migrator';
GRANT CREATE ON DATABASE postgres TO ra_migrator;
