#!/bin/sh
set -eu

: "${GLITCHTIP_DB_PASSWORD:?set in the private Compose environment}"
: "${GLITCHTIP_SECRET_KEY:?set in the private Compose environment}"
case "$GLITCHTIP_DB_PASSWORD" in
    *[!a-zA-Z0-9._~-]*)
        echo "GLITCHTIP_DB_PASSWORD must use URL-safe characters" >&2
        exit 1
        ;;
esac

# The session lock serializes repeated starts. CREATE DATABASE cannot run
# inside a transaction. psql quotes the secret as a SQL literal.
psql --no-psqlrc --quiet --set=ON_ERROR_STOP=1 <<'SQL'
\getenv password GLITCHTIP_DB_PASSWORD
SELECT pg_advisory_lock(hashtextextended('campus:glitchtip:bootstrap', 0));
SELECT 'CREATE ROLE campus_glitchtip LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'campus_glitchtip')
\gexec
ALTER ROLE campus_glitchtip NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION
    NOBYPASSRLS PASSWORD :'password';
SELECT 'CREATE DATABASE campus_glitchtip OWNER campus_glitchtip'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'campus_glitchtip')
\gexec
REVOKE ALL ON DATABASE campus_glitchtip FROM PUBLIC;
SQL
