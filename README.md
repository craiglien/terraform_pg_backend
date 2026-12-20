<div align="center">

# terraform_pg_backend

**A small, auditable PostgreSQL server for Terraform state.**

Pigsty-inspired Postgres in a single container, with audit logging and point-in-time backups, ready to use as a Terraform `pg` backend.

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-336791?logo=postgresql&logoColor=white)
![Terraform](https://img.shields.io/badge/Terraform-pg%20backend-7B42BC?logo=terraform&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-container-2496ED?logo=docker&logoColor=white)
![Status](https://img.shields.io/badge/status-lab%20%2F%20demo-orange)

</div>

---

## What this is

Terraform can keep its state in Postgres instead of a local file, which gives a team
shared state and locking. This repo is the **Postgres side** of that: a container
image, a first-boot setup script, and a [Taskfile](https://taskfile.dev) that runs it.

It does not contain Terraform of its own. The consumer is
[`craiglien/local_terraform`](https://github.com/craiglien/local_terraform), pulled in as a
git submodule. It is a tiny demo whose only resource is a local file, so you can see
real state land in Postgres with no cloud account.

- **PostgreSQL 16 + [pgaudit](https://github.com/pgaudit/pgaudit)**, installed from the official PGDG apt repo with a pinned key fingerprint (the build fails if it changes).
- **Audit logging** of every write and DDL statement, plus connections and lock waits.
- **[pgBackRest](https://pgbackrest.org)** with WAL archiving: full backups and restore to a chosen point in time.
- **Several Terraform instances**, each with its own database in the one container.
- Inspired by [Pigsty](https://pigsty.io). Nothing here installs from Pigsty's repo today.

## How it fits together

```mermaid
flowchart LR
    subgraph host["Your machine"]
        T1["Terraform<br/>.instances/1"]
        T2["Terraform<br/>.instances/2"]
        T3["Terraform<br/>.instances/3"]
        subgraph c["container: pg-tfstate"]
            PG[("PostgreSQL 16<br/>pgaudit")]
            BR["pgBackRest"]
        end
        V1[("volume<br/>pg-tfstate-data")]
        V2[("volume<br/>pg-tfstate-backup")]
    end
    T1 -->|terraform_backend| PG
    T2 -->|terraform_backend_2| PG
    T3 -->|terraform_backend_3| PG
    PG --- V1
    PG -->|archive WAL| BR --> V2
```

Each instance is a copy of the pinned `local_terraform` commit under `.instances/<N>/`,
so the submodule stays clean and instances never share a local file.

## Quick start

You need [Docker](https://www.docker.com/), [Task](https://taskfile.dev), [Terraform](https://developer.hashicorp.com/terraform/install) and git.

```bash
git clone --recurse-submodules git@github.com:craiglien/terraform_pg_backend.git
cd terraform_pg_backend

task build        # build the PostgreSQL image
task up           # start the container (port 5432, user postgres, password demo)
task init-all     # create three databases and run terraform init in each
task apply-all    # apply all three; state is written to Postgres
task state-all    # one row per instance, with size and sentinel
```

`task state-all` prints something like:

```
      db           | id |  name   | bytes |                sentinel
-------------------+----+---------+-------+----------------------------------------
 terraform_backend |  1 | default |  1682 | sentinel: 8713d37 2026-12-20T11:56:47Z
 ...
```

The sentinel is the short git hash plus a UTC time, written into the demo resource
so each state row can be traced to a run.

### Look at the data

```bash
docker exec -it pg-tfstate psql -U postgres -d terraform_backend
```

```sql
\dt terraform_remote_state.*
SELECT id, name, length(data) FROM terraform_remote_state.states;
SELECT jsonb_pretty(data::jsonb) FROM terraform_remote_state.states;
```

Or point any SQL client (DBeaver, TablePlus, ...) at `127.0.0.1:5432`, user `postgres`,
password `demo`, SSL off.

## Using it from your own Terraform

The backend block needs no connection string in code:

```hcl
terraform {
  backend "pg" {
    schema_name = "terraform_remote_state"
  }
}
```

```bash
export PG_CONN_STR="postgres://postgres:demo@127.0.0.1:5432/terraform_backend?sslmode=disable"
terraform init
```

## Tasks

Run `task --list` for the full list.

| Task | What it does |
| --- | --- |
| `build` / `up` / `down` | Build the image; start the container; remove it (volumes are kept) |
| `psql -- -c '...'` | Run a one-off `psql` command in the container |
| `init` / `plan` / `apply` / `state` | Terraform workflow for one instance: `task apply INSTANCE=2` (default 1) |
| `init-all` / `apply-all` / `state-all` | Same, for instances 1, 2 and 3 |
| `db-create` | Create an instance's database if it is missing |
| `backup` / `backup-info` | Full pgBackRest backup; show backups and WAL archive status |
| `restore-test` | Restore the latest backup into a scratch container and read the state row |
| `restore-pitr -- '<time>'` | Restore to a point in time in a scratch container |
| `check` | Print the PostgreSQL version and confirm pgaudit is installed |

`task plan` runs `plan -refresh-only`, because the demo's sentinel changes on every run
and a normal plan would always show a difference.

## Backups and point-in-time restore

Archiving starts on first boot (stanza `main`, repo on the `pg-tfstate-backup` volume).

```bash
task backup
task backup-info
task restore-pitr -- '2026-12-20 11:00:00+00'
```

Restores run in a throwaway container with archiving off, so a test restore can never
write into the real WAL archive. The target time must be after the base backup finished.
A daily schedule is documented in [`CONTEXT.md`](CONTEXT.md) but is not installed for you.

## Audit logging

pgaudit logs `write` and `ddl` statements. Postgres logs connections, disconnections
and lock waits. Everything goes to the container log:

```bash
docker logs pg-tfstate | grep AUDIT
docker logs pg-tfstate | grep 'connection authorized'
```

Terraform sends the state as bound parameters, and pgaudit does not log parameters, so
the state payload does not appear in the log. Reads are not audited.

## Status and limits

This is a lab and a demo, not a hardened service.

- Single shared `postgres` user with password `demo`, so audit logs cannot say *who*. Per-engineer roles are not done yet.
- No TLS (`sslmode=disable`).
- The backup repository lives on the same host as the data. Back that disk up elsewhere.
- Only a restore to the latest backup and to a point in time have been tested. Backups are not scheduled.

Decisions, results and the roadmap are recorded in [`CONTEXT.md`](CONTEXT.md).

## Repository layout

```
Dockerfile        PostgreSQL 16, pgaudit and pgBackRest from PGDG
entrypoint.sh     first-boot setup: initdb, audit settings, archiving
Taskfile.yml      everything you run
local_terraform/  git submodule: the demo Terraform
CONTEXT.md        decisions, results and phases
```

## License

[MIT](LICENSE)
