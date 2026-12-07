# db-schema

Hand-written Drizzle table definitions, shared by the API and the worker. They mirror the SQL files in `migrations/sql`, which are the source of truth. There is no drizzle-kit: nothing is generated or pulled from the database.

## Status

Empty (`src/index.ts` exports nothing). Tables are added here as the migrations that create them land, starting in Phase 1.

## Rules

- A column added in SQL is added here by hand, and the reverse.
- The partitioned `events` parent table is defined by hand. The daily partition child tables are not defined in this package.
- A CI test (planned) compares these definitions with a freshly migrated database to catch drift.
- Table definitions describe the columns the services use; policies, grants and row-level security live only in the migrations.