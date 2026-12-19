# CONTEXT.md — terraform_pg_backend

## Purpose
Postgres-backed Terraform state (`backend "pg"`) for a low-demand lab that
needs to be reliable. This repo owns the Postgres side only. It contains no
Terraform of its own.

## Constraints
- No Terraform written here. The Terraform code is the git submodule
  `craiglien/local_terraform` (https://github.com/craiglien/local_terraform),
  which serves as the test consumer.
- Backend config lives outside the submodule (`backend.tf` or
  `-backend-config`) so the submodule stays pristine and pinned.
- Shell is bash only. No sudo. Python via global uv venv (see user CLAUDE.md).
- `GUARDRAIL.loc.md`: do not create, modify, or commit it unless told to.

## Architecture (decided)
- Runtime: slim Debian 13 container, Postgres 18 as PID 1 (via gosu), packages
  from the Pigsty repo through the `pig` CLI (https://pigsty.io). Not full
  Pigsty and not systemd-in-Docker.
- Host: this Mac under Docker Desktop/Colima/OrbStack. Data lives on a named
  volume or bind mount. macOS bind-mount permission and perf quirks are possible.
- Port: 5432. Credentials: demo/demo for now. Per-engineer roles, with a
  group role to attribute audit entries, are deferred.
- TLS: deferred until the basic flow works. Connection strings use `sslmode=disable`.
- Reliability: single node, `restart: unless-stopped`, pgBackRest with
  WAL archiving for PITR. The repo is on the same host, in a separate
  volume. This is NOT off-box and must be fixed before calling the lab reliable.
- Audit: pgaudit (`write, ddl`), log_connections/disconnections,
  log_lock_waits, log_statement='ddl'. Logs go to container stdout or files.
  No Loki or Grafana. Never set log_statement='all' (it dumps state blobs).

## Deferred / undecided
- Doc export of "how many records": wait until real data exists and look at it
  by hand with psql before deciding what to report. No exporter, no auto-commit.
- TLS, per-engineer auth, off-box backup target, log aggregation.

## Unverified claims from idea.txt (check before relying on them)
- `pig` install URL and version (1.14.1), and `pig install pgaudit` on Debian 13.
- That the pg backend uses schema `terraform_remote_state`, table `states`,
  and advisory locks. Confirm against the Terraform version in use.
- The entrypoint in idea.txt is a draft: it runs `psql` without gosu, uses
  0.0.0.0/0 in pg_hba, and lacks pgBackRest and archive_command setup.

## Phases and milestones
Each milestone has a sentinel, an observed result that must be seen before
moving on or committing.

### Phase 0: Scaffold
- `git init`, add `local_terraform` as a submodule, read what it provisions.
- Sentinel: `git submodule status` shows a pinned commit, and `terraform
  validate` passes inside the submodule.

### Phase 1: Postgres up
- Build the image and run it with compose. Demo creds, no TLS.
- Sentinel: `pg_isready` succeeds, and `psql` connects with demo/demo from the host.
- Sentinel: `docker restart` brings it back with data intact.

### Phase 2: Terraform uses it
- Add the backend config outside the submodule and migrate state.
- Sentinel: `terraform plan` reports no changes, and a row exists in
  `terraform_remote_state.states`.
- Sentinel: two concurrent applies, where the second blocks on the lock.

### Phase 3: Backup and restore
- Add pgBackRest with WAL archiving to the local volume.
- Sentinel: a full backup completes, and a restore into a scratch
  container reproduces the same state row.

### Phase 4: Audit tuning (ongoing, no end date)
- Watch the pgaudit and connection logs while real plans and applies run.
- Tune: log volume (state blobs must not land in logs), which statements
  matter, disk growth, lock-wait noise.
- Output: a short "what we log and why" note in CONTEXT.md. Once there is
  real data, decide the doc export and the deferred items
  (TLS, per-engineer roles, off-box backups).
