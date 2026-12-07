-- One-time (but idempotent) bootstrap. Run as the postgres superuser.
-- psql variables: db, owner_pw, api_pw, worker_pw  (passed by bootstrap.sh)
\set ON_ERROR_STOP on

-- Roles. Created only if missing; attributes and passwords are re-applied on every run,
-- so changing a password in .env and re-running bootstrap rotates it.
SELECT 'CREATE ROLE app_owner LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app_owner') \gexec
SELECT 'CREATE ROLE api_app LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'api_app') \gexec
SELECT 'CREATE ROLE worker_app LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'worker_app') \gexec

-- app_owner: owns every object, runs migrations. Never used by a running service.
ALTER ROLE app_owner WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS
  PASSWORD :'owner_pw';
-- api_app: used by the NestJS API. Row-level security applies.
ALTER ROLE api_app WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS
  PASSWORD :'api_pw';
-- worker_app: used by the rollup worker. Exempt from RLS, but only granted its own tables.
ALTER ROLE worker_app WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS
  PASSWORD :'worker_pw';

-- Database, owned by app_owner.
SELECT format('CREATE DATABASE %I OWNER app_owner', :'db')
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db') \gexec

REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"db" TO app_owner, api_app, worker_app;

-- Schema-level access inside the new database.
\connect :db
ALTER SCHEMA public OWNER TO app_owner;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO api_app, worker_app;
-- Table and sequence grants are NOT here: they live in the migrations.