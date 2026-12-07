# migrations

Hand-written, versioned SQL applied by [node-pg-migrate](https://github.com/salsita/node-pg-migrate) in a separate one-off step, run as `app_owner`. Services never migrate at startup, so instances cannot race and the worker never starts before its tables exist.

## Files

`sql/NNNN_name.sql`, applied in name order. Each file has an up and a down section:

```sql
-- Up Migration
...
-- Down Migration
...
```

| File | What it does |
|---|---|
| `0001_baseline.sql` | default privileges for `api_app`; `app_current_org_id()` used by RLS policies |
| `0002_rls_probe.sql` | throwaway table that proves grants and RLS work; drop it in the first real tenancy migration (Phase 1) |

## Rules for every migration

- **Grants:** `api_app` gets table and sequence rights automatically through default privileges. `worker_app` gets nothing by default: grant it explicitly on exactly the tables it writes.
- **Row-level security:** every tenant table enables RLS and gets a policy using `app_current_org_id()`. A missing org setting returns no rows.
- The owner is exempt from RLS (no `FORCE`), which is why the API must never connect as the owner.
- Add a check to `infra/postgres/verify.sql` when you add a new kind of grant or policy.

## Run

With the stack (what CI and deploys do): bootstrap, then migrate.

```bash
docker compose run --rm --build migrate      # also runs db-bootstrap first
docker compose logs migrate                  # should end with "Migrations complete!"
```

From your machine, against the Compose Postgres (use the host port from `.env`):

```bash
export DATABASE_URL=postgres://app_owner:<APP_OWNER_PASSWORD>@localhost:5432/analytics
pnpm --filter @analytics/migrations run migrate up
pnpm --filter @analytics/migrations run migrate down 1    # undo the last one
```

Then prove the permissions: see `infra/postgres/README.md`.

## Notes

- Use letters and digits in `APP_OWNER_PASSWORD`; it goes into a connection URL.
- node-pg-migrate keeps its bookkeeping in the `pgmigrations` table, which `api_app` and `worker_app` cannot read.
- Each migration runs in a transaction. Anything that cannot (for example `CREATE INDEX CONCURRENTLY`) needs special handling.