-- Proves grants, default privileges and RLS. Run as the postgres superuser against the app
-- database, after migrations. Everything is rolled back; any failed ASSERT aborts the run.
--
--   docker compose exec -T postgres psql -U postgres -d analytics -v ON_ERROR_STOP=1 -f - < infra/postgres/verify.sql
\set ON_ERROR_STOP on
BEGIN;

-- Seed two orgs as the owner (RLS does not apply to the table owner).
SET LOCAL ROLE app_owner;
INSERT INTO rls_probe (org_id, note) VALUES
  ('11111111-1111-1111-1111-111111111111', 'org A'),
  ('22222222-2222-2222-2222-222222222222', 'org B');

-- api_app with no org set sees nothing.
SET LOCAL ROLE api_app;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM rls_probe) = 0, 'api_app without an org must see 0 rows';
END $$;

-- api_app acting for org A sees only org A.
SET LOCAL app.current_org_id = '11111111-1111-1111-1111-111111111111';
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM rls_probe) = 1, 'api_app must see exactly its own org';
  ASSERT (SELECT note FROM rls_probe) = 'org A', 'api_app saw the wrong org';
END $$;

-- api_app cannot write a row for another org.
DO $$ BEGIN
  BEGIN
    INSERT INTO rls_probe (org_id, note) VALUES ('22222222-2222-2222-2222-222222222222', 'sneaky');
    RAISE EXCEPTION 'cross-tenant insert was allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- api_app cannot read the migration bookkeeping table.
DO $$ BEGIN
  BEGIN
    PERFORM 1 FROM pgmigrations;
    RAISE EXCEPTION 'api_app could read pgmigrations';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- worker_app bypasses RLS (sees both orgs), may insert, but has no DELETE.
SET LOCAL ROLE worker_app;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM rls_probe) = 2, 'worker_app must see all orgs';
  INSERT INTO rls_probe (org_id, note) VALUES ('22222222-2222-2222-2222-222222222222', 'worker row');
  BEGIN
    DELETE FROM rls_probe;
    RAISE EXCEPTION 'worker_app could delete';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- Default privileges: a table created later is usable by api_app but not by worker_app.
SET LOCAL ROLE app_owner;
CREATE TABLE _default_privs_probe (id int);
SET LOCAL ROLE api_app;
DO $$ BEGIN
  PERFORM 1 FROM _default_privs_probe;
END $$;
SET LOCAL ROLE worker_app;
DO $$ BEGIN
  BEGIN
    PERFORM 1 FROM _default_privs_probe;
    RAISE EXCEPTION 'worker_app got a default grant it should not have';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

\echo 'OK: grants, default privileges and RLS behave as designed'
ROLLBACK;