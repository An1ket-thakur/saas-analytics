-- Up Migration

-- Default privileges: every table/sequence app_owner creates in public from now on
-- is usable by api_app. (RLS, not grants, is what separates tenants.)
-- worker_app gets NOTHING by default: each migration grants it only the tables it writes.
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO api_app;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA public
  GRANT USAGE, SELECT ON SEQUENCES TO api_app;

-- The org the current transaction acts for. The API sets it per transaction:
--   SELECT set_config('app.current_org_id', '<uuid>', true);
-- Unset gives NULL (after a transaction ends, Postgres leaves '' behind, hence nullif),
-- and `org_id = NULL` matches no rows, so a missing value returns nothing.
CREATE FUNCTION app_current_org_id() RETURNS uuid
  LANGUAGE sql STABLE
  AS $$ SELECT nullif(current_setting('app.current_org_id', true), '')::uuid $$;

-- Down Migration

DROP FUNCTION app_current_org_id();
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA public
  REVOKE USAGE, SELECT ON SEQUENCES FROM api_app;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA public
  REVOKE SELECT, INSERT, UPDATE, DELETE ON TABLES FROM api_app;