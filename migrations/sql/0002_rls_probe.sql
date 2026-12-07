-- Up Migration

-- THROWAWAY table that proves grants, default privileges and RLS work end to end
-- (see infra/postgres/verify.sql). Drop it in the first real tenancy migration (Phase 1).
CREATE TABLE rls_probe (
  id     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  note   text NOT NULL
);

ALTER TABLE rls_probe ENABLE ROW LEVEL SECURITY;

-- api_app already has table rights through default privileges; this policy limits it to its org.
-- WITH CHECK stops it writing a row for any other org.
CREATE POLICY tenant_isolation ON rls_probe
  FOR ALL TO api_app
  USING (org_id = app_current_org_id())
  WITH CHECK (org_id = app_current_org_id());

-- worker_app has no default rights: grant exactly what it needs. It bypasses RLS (role attribute).
GRANT SELECT, INSERT ON rls_probe TO worker_app;

-- Down Migration

DROP TABLE rls_probe;