# CONTEXT.md — terraform_pg_backend

## Purpose
Postgres-backed Terraform state (`backend "pg"`) for a low-demand lab that
needs to be reliable. This repo owns the Postgres side only. It contains no
Terraform of its own.

## Constraints
- No Terraform written here. The Terraform code is the git submodule
  `craiglien/local_terraform` (https://github.com/craiglien/local_terraform),
  which serves as the test consumer.
- The submodule already declares `backend "pg"` (`schema_name =
  "terraform_remote_state"`) and reads `PG_CONN_STR` from the environment, so
  no backend file is added. We never modify the submodule; it stays pinned.
- The submodule's own Taskfile is not used: its `up`/`down`/`state` hardcode a
  container named `tf-pg` and its own `PG_CONN_STR`, and `up` binds port 5432.
  Do not run its `task up` while our container is running.
- Our own `Taskfile.yml` at the repo root drives our Postgres and runs
  `terraform -chdir=.instances/<N>` (see Multiple instances) with our `PG_CONN_STR`.
- Shell is bash only. No sudo. Python via global uv venv (see user CLAUDE.md).
- `GUARDRAIL.loc.md`: do not create, modify, or commit it unless told to.

## Architecture (decided)
- Runtime: slim Debian 13 container, PostgreSQL 16 (stable over new) as PID 1
  (image runs as user `postgres`, no gosu). Not full Pigsty and not systemd-in-Docker. Pin `PG_MAJOR=16`,
  with the major version in the data path, so an upgrade is a deliberate migration.
- Packages: no `pig`, no pipe-to-shell. Add apt repos with fingerprint-checked
  keys (verified 2026-12-19 on Debian 13 arm64): PGDG
  (`apt.postgresql.org`, key `B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8`) for
  `postgresql-16`, `postgresql-16-pgaudit`, `pgbackrest`; Pigsty's pgsql repo
  (`repo.pigsty.io/apt/pgsql/trixie`, key
  `9592A7BC7A682E7333376E09E7935D8DB9BD8B20`) for its extensions. Pigsty's repo
  has no core PG or pgaudit. Pigsty is https://pigsty.io.
- Host: this Mac under Docker Desktop/Colima/OrbStack. Data lives on a named
  volume or bind mount. macOS bind-mount permission and perf quirks are possible.
- Port: 5432. Database `terraform_backend`, user `postgres`, password `demo`
  (matches the submodule's demo). Demo only: a superuser undercuts audit
  attribution. Per-engineer roles, with a group role, are deferred.
- Connection string: `postgres://postgres:demo@127.0.0.1:5432/terraform_backend?sslmode=disable`
- TLS: deferred until the basic flow works. Connection strings use `sslmode=disable`.
- Run: `docker run --restart unless-stopped` with named volume
  `pg-tfstate-data` via the Taskfile (`up`/`psql`/`down`). No compose file;
  add one only if wanted later.
- Reliability: single node, restart policy, pgBackRest with
  WAL archiving for PITR. The repo is on the same host, in a separate
  volume. This is NOT off-box and must be fixed before calling the lab reliable.
- Audit: pgaudit (`write, ddl`), log_connections/disconnections,
  log_lock_waits, log_statement='ddl'. Logs go to container stdout or files.
  No Loki or Grafana. Never set log_statement='all' (it dumps state blobs).

## Multiple instances (decided 2026-12-20)
- Purpose: three copies of the same `local_terraform` commit, each with its own
  database in the one container, to test several states and to give the report
  more than one row. Likely future direction: different repos or environments.
- Instance N in {1,2,3}. Database: `terraform_backend` for 1,
  `terraform_backend_2`, `terraform_backend_3`. Each has its own
  `terraform_remote_state.states` and its own lock. Backups, WAL, and the audit
  log are shared (one cluster), and `restore-pitr` restores all databases.
- Why copies: `main.tf` writes `hello.txt` via `path.module`, and `.terraform/`
  records the backend config, so one shared directory would make instances
  fight. Each instance runs from `.instances/<N>/`, extracted from the pinned
  submodule commit with `git archive`. The submodule is never run in.
- `.instances/` is hidden through `.git/info/exclude` (local, not committed);
  the Taskfile adds the line if it is missing. A fresh clone gets it on first use.
- Usage: `task init|plan|apply|state INSTANCE=N` (default 1); `init-all`,
  `apply-all`, `state-all` loop over 1 to 3 by calling `task ... INSTANCE=$i`.
  Task limitation found while testing: vars derived from `INSTANCE` (`DB`,
  `DIR`) are not recomputed when a task is called from another task or a global
  `env:`, so `PG_CONN_STR` is set per task and the `-all` loops use subprocesses.
- Observed: three databases each with one `default` row (1682 bytes); re-applying
  only instance 2 changed only its sentinel; refresh-only plan exits 0 for all
  three; the submodule and `git status` stay clean; one backup covers all three.
- Databases are created by an idempotent Taskfile task (with `CREATE EXTENSION
  pgaudit`), not by the entrypoint, so the existing data volume keeps working.

## Deferred / undecided
- Doc export of "how many records": wait until real data exists and look at it
  by hand with psql before deciding what to report. No exporter, no auto-commit.
- TLS, per-engineer auth, off-box backup target, log aggregation.

## Unverified claims from idea.txt (check before relying on them)
- `pig` is dropped (GUARDRAIL forbids pipe-to-shell installers, and the
  docs/idea.txt versions disagree). Revisit only if an extension needs it.
- Open (Phase 2): `main.tf` writes `hello.txt` into the submodule, and
  `terraform init` writes `.terraform/` and a lock file there, dirtying the
  pinned checkout. Decide how to keep it clean (e.g. `TF_DATA_DIR`, ignore rules).
- That the pg backend uses schema `terraform_remote_state`, table `states`,
  and advisory locks. Confirm against the Terraform version in use.
- pgaudit logs full statement text (seen: `AUDIT: SESSION,...,WRITE,INSERT,,,
  insert into t values (42)`). Whether Terraform state blobs land in the log
  depends on whether the pg backend binds them as parameters. Check in Phase 4.
- `entrypoint.sh` has no pgBackRest or `archive_command` setup yet (Phase 3).
  `pg_hba` allows scram from any address, which is fine for the lab, not beyond.

## Phases and milestones
Each milestone has a sentinel, an observed result that must be seen before
moving on or committing.

### Phase 0: Scaffold (DONE)
- Submodule `local_terraform` pinned at `98dd9c7`.
- Observed: `git submodule status` shows the pin, and `terraform validate`
  passed from a scratch copy (init needs `-backend=false`).

### Phase 1: Postgres up (DONE)
- Dockerfile, `entrypoint.sh`, Taskfile (`build`, `check`, `up`, `psql`, `down`).
- Observed: scram login as demo/demo over the published port from a second
  container (no `psql` on this Mac), wrong password rejected, a row survived
  `docker restart`, pgaudit logged the write, `PostgreSQL 16.16`.
- Bad `PGDG_KEY_FPR` build arg makes the build fail (key pinning works).

### Phase 2: Terraform uses it (DONE)
- Our Taskfile exports `PG_CONN_STR` and runs `terraform -chdir=local_terraform`
  (`init`, `plan`, `apply`, `state`). No backend migration was needed.
- Observed: `apply` created one row in `terraform_remote_state.states`
  (`default`, 1682 bytes, sentinel `78fa9b9 <UTC time>`); no local `tfstate`
  file; the submodule checkout stayed clean (its own `.gitignore` covers
  `.terraform/` and `hello.txt`, and no lock file is written).
- A plain `plan` always shows a change (the `sentinel` variable changes per run),
  so `task plan` is `-refresh-only`. Observed exit 0 after apply.
- Lock: held `pg_advisory_lock(1)` (the `states.id`) in a psql session and ran
  terraform with `-lock-timeout=5s`: "Error acquiring the state lock ...
  Workspace is already locked: default". Not yet tried: two real applies.

### Phase 3: Backup and restore (DONE, repo is still on-host)
- Observed: first-boot `stanza-create` and WAL push worked; `task backup` (full,
  3.9MB in repo) and `task backup-info` report `status: ok`; `task restore-test`
  restored into a scratch container and returned the same state row as the live
  DB (`default|1682|sentinel: 09993a8 2026-12-19T17:10:17Z`). The WAL archive
  max stayed at `...03` after the restore, so the scratch copy did not push WAL.
- PITR observed: with state B written at `17:13:24Z`, a target of
  `2026-12-19 17:13:28+00`, and state C written at `17:13:31Z` (live), `task
  restore-pitr -- '<time>'` returned B. The target must be after the base
  backup's stop time, and WAL past the target must be archived (`pg_switch_wal`).
  `task restore-pitr` with no argument fails its precondition.
- Off-box: not needed. The drive storage this runs on is already backed up.
- Schedule (NOT installed; installing is a change to the host's crontab): run
  `0 2 * * * cd /Users/clien/src/terraform_pg_backend && /opt/homebrew/bin/task backup >> ~/tfstate-backup.log 2>&1`.
  It only runs while the Mac is awake and Docker is up. With
  `repo1-retention-full=2` and a daily full, the PITR window is about two days.
- Not done: scheduled backups actually running, differential/incremental backups.
- Add pgBackRest (PGDG) with WAL archiving to a separate named volume
  `pg-tfstate-backup` at `/var/lib/pgbackrest`, stanza `main`. Config is written
  in the Dockerfile; `archive_command` and `stanza-create` run in the entrypoint
  on first boot. Existing demo data is expendable: the volume is recreated.
- A restore test must use `--archive-mode=off` so the scratch copy never
  pushes WAL into the shared repo.
- Sentinel: a full backup completes, and a restore into a scratch
  container reproduces the same state row.

### Phase 4: Audit tuning (ongoing, no end date)
- Findings so far (2 applies, 16 connections): the state payload does NOT reach
  the log. Terraform writes `INSERT INTO "terraform_remote_state".states (name,
  data) VALUES ($1, $2)` with bound parameters, and pgaudit logs `<not logged>`
  for them; longest log line was 293 chars. Keep `pgaudit.log_parameter` off.
- Reads (`SELECT`, lock calls) are not audited because `pgaudit.log` is
  `write, ddl`. Connection logs show only that `postgres` connected: with the
  shared demo user there is no per-engineer attribution until roles exist.
- No `log_lock_waits` entries yet (no real contention).
- Watch the pgaudit and connection logs while real plans and applies run.
- Tune: log volume (state blobs must not land in logs), which statements
  matter, disk growth, lock-wait noise.
- Output: a short "what we log and why" note in CONTEXT.md. Once there is
  real data, decide the doc export and the deferred items
  (TLS, per-engineer roles, off-box backups).
