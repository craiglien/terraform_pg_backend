FROM debian:13-slim

ARG PG_MAJOR=16
# PGDG signing key, https://www.postgresql.org/download/linux/debian/
ARG PGDG_KEY_FPR=B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl gnupg \
    && install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL -o /tmp/pgdg.asc https://www.postgresql.org/media/keys/ACCC4CF8.asc \
    && [ "$(gpg --show-keys --with-colons /tmp/pgdg.asc | awk -F: '$1=="fpr"{print $10; exit}')" = "${PGDG_KEY_FPR}" ] \
    && gpg --dearmor < /tmp/pgdg.asc > /etc/apt/keyrings/pgdg.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/pgdg.gpg] https://apt.postgresql.org/pub/repos/apt trixie-pgdg main" \
        > /etc/apt/sources.list.d/pgdg.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        "postgresql-${PG_MAJOR}" "postgresql-${PG_MAJOR}-pgaudit" pgbackrest \
    && apt-get purge -y curl gnupg && apt-get autoremove -y \
    && rm -rf /var/lib/apt/lists/* /tmp/*

ENV PG_MAJOR=${PG_MAJOR} \
    PATH="/usr/lib/postgresql/${PG_MAJOR}/bin:${PATH}"
ENV PGDATA=/var/lib/postgresql/${PG_MAJOR}/data

# Drop the cluster the package pre-creates; entrypoint.sh runs initdb into PGDATA.
RUN pg_dropcluster "${PG_MAJOR}" main \
    && install -d -o postgres -g postgres -m 0700 "${PGDATA}" \
    && install -d -o postgres -g postgres -m 0750 /var/lib/pgbackrest \
    && printf '%s\n' \
        '[global]' \
        'repo1-path=/var/lib/pgbackrest' \
        'repo1-retention-full=2' \
        'log-level-console=info' \
        '' \
        '[main]' \
        "pg1-path=${PGDATA}" > /etc/pgbackrest.conf

COPY --chmod=0755 entrypoint.sh /usr/local/bin/entrypoint.sh

VOLUME ["/var/lib/postgresql/16/data", "/var/lib/pgbackrest"]
EXPOSE 5432
USER postgres
ENTRYPOINT ["entrypoint.sh"]
CMD ["postgres"]
