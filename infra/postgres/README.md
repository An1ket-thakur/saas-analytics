# infra/postgres

## `bootstrap.sh` and `bootstrap.sql`

Create the database and the three roles. Run as the `postgres` superuser, by the one-off `db-bootstrap` Compose service. Safe to re-run: missing things are created, and role attributes and passwords are re-applied every time, so changing a password in `.env` and re-running rotates it.

| Role | Used by | Notes |
|---|---|---|
| `postgres` | bootstrap only | superuser; the apps never use it |
| `app_owner` | the `migrate` service | owns every object; not a superuser; exempt from RLS as table owner |
| `api_app` | the NestJS API | row-level security applies |
| `worker_app` | the rollup worker | `BYPASSRLS`, but rights only on the tables it is granted |

Bootstrap also revokes public access to the database and the `public` schema and grants `CONNECT` and schema `USAGE` to the app roles. Table grants and policies live in the migrations.

Re-run it by hand: `docker compose run --rm db-bootstrap`.

## `verify.sql`

Proves grants, default privileges and row-level security, then rolls everything back. A failed assertion aborts with an error.

```bash
docker compose exec -T postgres psql -U postgres -d analytics -v ON_ERROR_STOP=1 -f - < infra/postgres/verify.sql
```

It checks that `api_app` sees nothing without an org, sees only its own org's rows once one is set, cannot write another org's rows or read `pgmigrations`; that `worker_app` sees all orgs, can insert, cannot delete; and that a table created later is usable by `api_app` but not `worker_app`.