#!/bin/sh
# Creates the database and the three roles. Idempotent: safe to re-run.
# Runs as the postgres superuser, from the one-off `db-bootstrap` Compose service.

set -eu

: "${POSTGRES_SUPERUSER:?}" "${POSTGRES_SUPERUSER_PASSWORD:?}" "${DB_NAME:?}"
: "${APP_OWNER_PASSWORD:?}" "${API_APP_PASSWORD:?}" "${WORKER_APP_PASSWORD:?}"

export PGHOST="${PGHOST:-postgres}"
export PGUSER="$POSTGRES_SUPERUSER"
export PGPASSWORD="$POSTGRES_SUPERUSER_PASSWORD"
export PGDATABASE=postgres

exec psql -X -v ON_ERROR_STOP=1 \
  -v db="$DB_NAME" \
  -v owner_pw="$APP_OWNER_PASSWORD" \
  -v api_pw="$API_APP_PASSWORD" \
  -v worker_pw="$WORKER_APP_PASSWORD" \
  -f "$(dirname "$0")/bootstrap.sql"