# SaaS Analytics ![CI Status](https://github.com/An1ket-thakur/saas-analytics/actions/workflows/ci.yml/badge.svg)
 
A multi-tenant analytics and observability platform: customers send events over HTTP, the platform stores and counts them, rolls them up into hourly and daily totals, shows dashboards, and bills by usage. This is a learning project. It optimises for understanding and a clean demo, not for scale or sales.
 
> **Status:** Phase 0 (foundations). The walking skeleton runs; no product features yet. Sections marked *TODO* are filled in as each phase lands.
 
## 1. What it does
 
*TODO (Phase 6):* a short product description and screenshots. Example: "Acme Fit" sends `workout_completed` events, sees volume and top events, hits the Free plan cap, upgrades to Pro, and the limit rises.
 
## 2. Architecture
 
*TODO (Phase 6):* diagram and a paragraph per component. The plan and decisions live in the project docs (`saas-analytics-plan.md`, `saas-analytics-product-spec.md`).
 
| Part | Tech | Job |
|---|---|---|
| Gate (`services/ingestion`) | Go | `POST /events`: auth, validate, rate limit, enqueue, reply 202 |
| Queue | RabbitMQ | durable buffer between gate and worker |
| Worker (`services/worker`) | Node.js | batch-write events with dedupe, update rollups |
| API (`services/api`) | NestJS, Drizzle | auth, orgs, RBAC, billing, dashboard queries |
| Dashboard (`services/dashboard`) | Next.js | charts, org switcher, billing screens |
| Database | PostgreSQL | tenants, events, rollups; row-level security |
 
Event lifecycle: customer app, gate (401 / 422 / 429 / quota), queue (202 returned), worker (dedupe on `event_id`), dashboard reads rollups.
 
## 3. Repository layout
 
```
services/   ingestion (Go), worker (Node), api (NestJS), dashboard (Next.js)
packages/   event-schema (JSON Schema contract), db-schema (hand-written Drizzle tables)
migrations/ hand-written SQL, applied by node-pg-migrate
infra/      postgres bootstrap and verification scripts
docs/       plan, product spec, ERD, API and event contracts
scripts/    dev.sh (build and run the stack)
compose.yaml, .env.example, .github/workflows/ci.yml
```
 
## 4. Quick start
 
Prerequisites: Docker with Compose, Node 22 (`.nvmrc`), pnpm (version pinned in `package.json`), Go 1.24.
 
```bash
cp .env.example .env                 # change the passwords
pnpm install
(cd services/ingestion && go mod tidy)
scripts/dev.sh up                    # builds images one at a time, then starts the stack
curl -X POST http://localhost:8080/test-message
scripts/dev.sh logs worker           # the message appears here
```
 
`scripts/dev.sh` takes `build`, `up`, `down`, `restart`, `logs` and `ps`, plus optional service names, for example `scripts/dev.sh build worker api`. They build one service at a time and pull the base images first. All Node images share one BuildKit cache for pnpm's package store, so a package is downloaded once and reused. Plain `docker compose up -d --build` works too, but builds in parallel, which can fail on a slow connection.
 
| URL | What |
|---|---|
| http://localhost:3000 | dashboard |
| http://localhost:3001/health | API |
| http://localhost:8080/readyz | gate |
| http://localhost:15672 | RabbitMQ management |
| http://localhost:8025 | Mailpit (caught emails) |
 
## 5. Configuration
 
*TODO:* one table of every environment variable, which service reads it, and its default. For now see `.env.example`.
 
## 6. Database
 
- **Roles:** `postgres` is used only to bootstrap. `app_owner` owns everything and runs migrations. `api_app` is subject to row-level security. `worker_app` bypasses it but is granted only its own tables.
- **Tenant isolation:** every query scopes by org, and Postgres row-level security backs it up. The API sets the current org per transaction, never per connection.
- **Migrations:** hand-written SQL in `migrations/sql`, run by the one-off `migrate` service. Services never migrate on startup.
- **Check it:** `docker compose exec -T postgres psql -U postgres -d analytics -v ON_ERROR_STOP=1 -f - < infra/postgres/verify.sql`
 
## 7. Testing and CI
 
GitHub Actions (`.github/workflows/ci.yml`) runs on pull requests and on pushes to `main`. A pull request runs only the jobs its files affect; a push to `main` (and a manual run) runs everything. The jobs are: Go checks, Node builds, database bootstrap + migrations + `verify.sql`, and a full-stack smoke test that sends a message through the gate and waits for the worker to log it.
 
*TODO:* unit and contract tests (Phase 2), image push and deploy (Phase 5).
 
## 8. Operations
 
*TODO (Phase 5):* logs, metrics (Prometheus, Grafana), health endpoints, deployment on the VPS, backups and a tested restore.
 
## 9. Runbook
 
*TODO (Phase 6):* what to check when events stop arriving, the queue backs up, a migration fails, or a webhook is missed.
 
## 10. Decisions and roadmap
 
The decisions and phases are in `docs/plan.md`; the product rules are in `docs/product-spec.md`; the database design is in `docs/erd.md`; the API and event contracts are in `docs/contracts/`. When a decision changes, update the doc in the same commit as the code.
 
Work happens on short-lived branches, one per build step (for example `phase-1/tenancy-migration`), merged into `main` through a pull request once CI is green. Finished phases are tagged (`phase-0`).
 
| Phase | Name | Status |
|---|---|---|
| 0 | Foundations | done |
| 1 | Identity and tenancy | not started |
| 2 | Ingestion pipeline | not started |
| 3 | Rollups and dashboard | not started |
| 4 | Plans and billing | not started |
| 5 | Observability and delivery | not started |
| 6 | Stretch | not started |