#!/usr/bin/env bash
set -euo pipefail

: "${PGDATA:?}"
: "${POSTGRES_PASSWORD:?POSTGRES_PASSWORD is required on first boot}"
POSTGRES_DB="${POSTGRES_DB:-terraform_backend}"

if [ ! -s "${PGDATA}/PG_VERSION" ]; then
    echo "Initializing PostgreSQL ${PG_MAJOR} in ${PGDATA}"
    pwfile="$(mktemp)"
    printf '%s' "${POSTGRES_PASSWORD}" > "${pwfile}"
    initdb -D "${PGDATA}" --username=postgres --pwfile="${pwfile}" \
        --auth-local=trust --auth-host=scram-sha-256 \
        --encoding=UTF8 --locale=C.UTF-8
    rm -f "${pwfile}"

    cat >> "${PGDATA}/postgresql.conf" <<EOF
listen_addresses = '*'
shared_preload_libraries = 'pgaudit'
log_connections = on
log_disconnections = on
log_lock_waits = on
log_statement = 'ddl'
pgaudit.log = 'write, ddl'
archive_mode = on
archive_command = 'pgbackrest --stanza=main archive-push %p'
EOF
    echo "host all all all scram-sha-256" >> "${PGDATA}/pg_hba.conf"

    pg_ctl -D "${PGDATA}" -o "-c listen_addresses=''" -w start
    psql -v ON_ERROR_STOP=1 --username postgres --dbname postgres \
        -c "CREATE DATABASE \"${POSTGRES_DB}\""
    psql -v ON_ERROR_STOP=1 --username postgres --dbname "${POSTGRES_DB}" \
        -c "CREATE EXTENSION pgaudit"
    pgbackrest --stanza=main stanza-create
    pg_ctl -D "${PGDATA}" -m fast -w stop
fi

exec "$@"
