# Multi-Tenant SaaS Analytics & Observability Platform: Plan

Last updated: 2026-12-07.

Companion doc: the product spec (event model, metrics, plans, design decisions).

## Overview

| Topic | Summary |
|---|---|
| Product | A hosted service where companies send events from their own apps. The platform stores and counts them, rolls them into hourly/daily totals, shows dashboards, and bills by usage. |
| Example | Customer 'Acme Fit' sends workout_completed events. They see volume, top events and active users, hit the Free plan cap (10k events/month), upgrade to Pro via Razorpay, and the limit rises. |
| Three products in one | 1) Event pipeline (ingestion, queue, workers). 2) Analytics dashboard (reads rollups). 3) Usage-metered SaaS business (multi-tenancy, plans, billing). |
| Real-world category | Product analytics / event analytics platform with usage-based billing. |
| Closest real products | Event + dashboards: PostHog, Mixpanel, Amplitude. Event pipeline: Segment. Usage billing: Stripe usage billing, Metronome, Lago. Monitoring layer: Datadog (in miniature). |
| 'Observability' means | Two things: the customer's event analytics, and the platform's own health (request rate, latency, errors, queue depth via Prometheus/Grafana). |
| Two halves | Event pipeline = hot path, high and spiky traffic, kept minimal. Control plane = users, orgs, billing, dashboards, low traffic with many business rules. Postgres sits between them. |
| Design principles | Reply to the customer at the gate before DB work; dashboards read pre-aggregated rollups; plan limits enforced at the gate so billing is part of the data path. |
| Project goal | Learning project, not for sale: optimize for understanding and a clean demo over scale or monetization. |
| Working mode | Planning and discussion happen in the main chat session; building happens in separate sessions. Single monorepo for all services. No connectors. This plan and the product spec live in the repo under docs/ and are what the code follows. |

## Architecture

| Component | Tech | Plane | Responsibility | Talks to |
|---|---|---|---|---|
| Customer apps | SDK / HTTP clients | External | Send events with an API key | Ingestion service |
| Ingestion service | Go, POST /events | Event pipeline | Auth, schema validation, plan rate limit, enqueue, reply 202. No direct database access; reads API key and plan data from a Redis cache | Queue, Redis |
| Queue | RabbitMQ | Event pipeline | Durable buffer between gate and worker (publisher confirms, consumer acks, retry limit, dead-letter queue) | Rollup worker |
| Rollup worker | Node.js | Event pipeline | Batch write raw events with dedupe, update hourly rollups, daily active users and event catalog in one transaction | PostgreSQL |
| PostgreSQL | PostgreSQL | Shared | Tenants, users, memberships, billing state, events, rollups. Separate owner, API and worker roles | Worker, Main API |
| Main API | NestJS (Drizzle) | Control plane | Auth, orgs, RBAC, invites, billing, dashboard queries | PostgreSQL, Redis, Razorpay, Resend |
| Dashboard | Next.js, Recharts | Control plane | Charts, org switcher, billing settings, paywall states | Main API |
| Razorpay | Test mode | External | Subscriptions, plans and webhooks (signature-verified, idempotent handling) | Main API |
| Email | Resend (production); Mailpit (local development) | External | Org invites (and later reports and alerts), sent through a small swappable email interface in the API | Main API |
| Observability | Prometheus + Grafana | Platform | Scrape metrics from every service | All services |

## Event lifecycle

| Step | Stage | What happens | Failure exit |
|---|---|---|---|
| 1 | Customer app | Sends POST /events with API key |  |
| 2 | Ingestion gate | Auth, schema validation, plan rate limit | 401, 422, 429, quota reached |
| 3 | Queue | Event buffered, 202 returned fast |  |
| 4 | Rollup worker | Batch write, dedupe on event_id, update rollups |  |
| 5 | Dashboard | Reads rollups, not raw events |  |

## Phase 0 decisions

Decided? = Yes means settled; the code follows it. No means not yet decided.

| Decision | Recommendation | Alternative | Decided? (Yes/No) | What it means |
|---|---|---|---|---|
| Queue | RabbitMQ | Redis Streams | Yes | Durable broker between the Go gate and the worker. Redis is still used for rate-limit counters and cache. |
| Delivery guarantee | At-least-once delivery plus an idempotent worker (dedupe on event_id) | At-most-once (loses events on a crash); exactly-once (impractical) | Yes | A message is redelivered if the worker crashes before acknowledging it, so duplicates can arrive. The worker skips events it already stored, so counts stay correct. |
| Tenant isolation | Use both: org_id scoping in every query, plus Postgres row-level security as a safety net | App-level scoping only (simpler) | Yes | App scoping is the primary rule. RLS makes the database refuse cross-tenant rows even if a query forgets the filter. |
| Billing provider | Razorpay test mode (available in India) | Stripe (invite-only for Indian businesses; individuals not eligible) | Yes | Razorpay Plans and Subscriptions. Verify webhook signatures and dedupe deliveries. |
| Ingestion language | Go | Node/Nest if the timeline slips | Yes | Hot-path service that validates and enqueues; keep it small and fast. |
| Container runtime | Docker | Podman | Yes | Dockerfile per service plus Docker Compose for local development. |
| Hosting | Hostinger VPS (KVM 2: 2 vCPU, 8 GB RAM, 100 GB SSD) running Docker Compose, after the project is complete | Render / Fly.io | Yes | Goal is to learn web hosting. Build images in CI and pull them on the VPS. Only the reverse proxy is public; run load tests from your own machine. |
| SDK | Not in the core plan; optional TypeScript package (init, track, flush) in the Phase 6 stretch | Skip it; use plain HTTP calls | Yes | Customers and the demo app can call POST /events directly. |
| Kubernetes | Skip until the end: Docker Compose is the main path; add k3d/minikube manifests only in the Phase 6 stretch | Never | No | Optional extra learning, not part of the MVP. |
| Repository layout | Single monorepo: services, shared packages (event schema, DB schema), top-level migrations, one Compose file, CI builds only changed services | Multiple repos | Yes | One repo for the whole project. Built layout: services/ (ingestion, worker, api, dashboard), packages/ (event-schema, db-schema), migrations/, infra/postgres/, docs/, compose.yaml, .github/workflows/ci.yml. |
| Package manager | pnpm workspaces | npm workspaces | Yes | Pinned in the root package.json (packageManager); one lockfile for all Node packages. |
| TypeScript and NestJS build | TypeScript 7 across the Node services; the NestJS API is built with plain tsc, no Nest CLI | Nest CLI with TypeScript 6 pinned in the API package | Yes | The Nest CLI needs the TypeScript compiler API, which 7.0 does not ship (expected in 7.1). Do not run the API through tsx: esbuild does not emit the decorator metadata that Nest's dependency injection needs. |
| Docs location | This plan and the product spec are kept in the repo under docs/ and are the source of truth for the code; edit them in the same commit as the change they describe | Keep them only in the planning Project | Yes | Build sessions and anyone cloning the repo can see the decisions. |
| Database roles | postgres used only for one-time bootstrap. Non-superuser app_owner owns all objects and runs migrations. api_app (RLS applies) and worker_app (exempt from RLS, rights only on its tables) run the services. Ingestion has no database access | postgres as owner and migrator | Yes | RLS does not apply to table owners, so the API must never connect as the owner (FORCE ROW LEVEL SECURITY is not used). Migrations include grants and default privileges: api_app gets table and sequence rights by default; worker_app gets nothing by default and is granted its tables explicitly. |
| Migrations | Hand-written SQL migration files applied by node-pg-migrate in a separate one-off migrate step run as app_owner (a Compose service the others wait on; same step in CI and deploys). Services never migrate at startup. A one-off, idempotent db-bootstrap service creates the database and roles first | Migrate on API startup; drizzle-kit generate | Yes | Avoids instances racing and the worker starting before its tables exist. |
| Worker language | Node.js; the event contract is a language-neutral schema file in the monorepo, checked by both Go and Node, with a contract test | Go | Yes |  |
| Query layer in NestJS | Drizzle ORM for queries only, with no drizzle-kit. The table definitions in the shared schema package are written by hand to match the SQL migrations, which are the source of truth. Recommended: a small CI test that compares the definitions against a freshly migrated database to catch drift (a column added in SQL but not in TypeScript, or the reverse). The partitioned events parent table is defined by hand; the daily partition child tables are not defined in the schema | TypeORM, Prisma; drizzle-kit pull | Yes |  |
| Event model | Open event names with an auto-built catalog; hard cap on Free (reject with a clear error, never silent) | Strict registry | Yes |  |
| Billing period | Anniversary-based: cycle starts on the org's signup date, usage resets monthly on that day (signed up 1 Dec, next cycle 1 Jan). Anchor day clamped in short months. Boundaries at midnight UTC | Calendar month | Yes | Anchor date stored on the org; quota counter keyed by org and cycle. |
| Cycle on plan change | Restart the cycle on the upgrade date so usage and Razorpay billing line up | Keep the signup anchor | Yes |  |
| Quota counting | Each accepted, stored event counts once after dedupe; rejected events do not count |  | Yes |  |
| Quota counter location | Fast Redis counter at the gate; rollups are the source of truth, with a periodic reconcile |  | Yes |  |
| Events table layout | Partition by day (range, UTC) on the event's own timestamp, partitioned from the start; dedupe key = project, event_id, event timestamp; gate rejects timestamps too old or too far in the future; drop partitions at 30 days, enforce Free's 7 days at read time; gate window: reject timestamps older than 7 days or more than 1 day in the future; scheduled job creates partitions 3 days ahead; no default partition (a missing partition fails loudly) | Plain table with a nightly delete job | Yes |  |
| Rollup updates | Worker, in one transaction: insert raw events ignoring duplicates, count only new ones by hour and event name, add counts to rollups, record new users and event names |  | Yes | Redelivery never double counts. |
| RLS context | API sets the current org per transaction (never per connection) via one NestJS helper that calls set_config('app.current_org_id', <org uuid>, true); policies compare org_id to the SQL function app_current_org_id() and return nothing if it is missing |  | Yes | One shared connection pool serves all orgs; the setting clears when the transaction ends. |
| RabbitMQ setup | Durable queue, publisher confirms, consumer acks, retry limit, dead-letter queue |  | Yes |  |
| API key format | Short readable prefix plus random secret; store only a hash; shown once |  | Yes |  |
| Key revocation at the gate | The API writes each key's data and plan limits to Redis when a key is created or the plan changes and deletes the entry when a key is revoked; entries do not expire; the API rebuilds the cache from Postgres at startup; an unknown key gets 401 | Short cache lifetime with the gate calling the API on a miss | Yes | The gate never touches the database. Details are in docs/erd.md. |
| Login and tokens | Short-lived access token plus refresh token, both in httpOnly cookies; rotate refresh token on use; SameSite plus protection on state-changing requests | One token; server sessions; localStorage | Yes |  |
| PostgreSQL version | PostgreSQL 18 | PostgreSQL 17 | Yes | Gives the built-in uuidv7() for the time-ordered ids. The Docker image keeps data in a version-specific folder, so the volume mounts at /var/lib/postgresql (not .../data). |
| Event ID rule | Required from the client | Server generates if missing | Yes | Events without one are rejected with 422; dedupe depends on it. |
| Event API shape | snake_case names everywhere; two endpoints, POST /events (one event) and POST /events/batch (all-or-nothing); required fields event_id, user_id, event_name, timestamp; optional flat properties (string or boolean values, numbers sent as strings); unknown fields rejected; quota exceeded returns 403, rate limited returns 429 | Batch only; per-event batch results; 429 for quota | Yes | Full rules and limits are in docs/contracts/post-events.md. Strings for numbers avoid float rounding (0.1 + 0.2) and big-integer loss; the platform never does math on property values. |
| Main API shape | Base path /v1; access token 15 minutes, refresh token 7 days; email verification and password reset from Phase 1; org id in the URL path (no server-side current org); cursor pagination; the same error format as ingestion; cookie auth with a CSRF header on state-changing requests; refresh-token reuse revokes all of the user's tokens; roles Owner, Admin, Member with a permission table; a resource in another org returns 404; analytics ranges past the plan's retention fail with 422 instead of being clamped | Org chosen by a header or session; bearer tokens | Yes | Full list and rules are in docs/contracts/api.md. Only the first phases' endpoints have bodies; billing, export, live feed and alerts have paths reserved. |
| Git workflow | One short-lived branch per build step (for example phase-1/tenancy-migration), merged into main through a pull request; main is protected (pull request required with no approvals, checks go, node, database and smoke must pass; branches need not be up to date); each finished phase is tagged (phase-0) | One long-lived branch per phase; direct pushes to main | Yes | Pull requests run only the jobs their files affect; a push to main runs everything. |
| Timestamps | Store client event time and server received time, all in UTC; dashboard converts for display | IST | Yes | IST is +5:30, so UTC hourly buckets would not line up with IST days. |
| Load target | Design for 300 events/sec sustained and 1,000/sec bursts; adjust after the Phase 2 baseline |  | Yes | A stress target, far above 1M events/month (about 0.4/sec on average). |
| ID format | Time-ordered UUIDs (UUIDv7) for entity tables; events keyed by project + event_id + event timestamp; rollups by natural keys | Random UUIDs; serial integers | Yes |  |
| Plan limits (v1) | Free vs Pro: eight limits (events per month, ingestion rate, events per batch request, distinct event names per project, projects per org, active API keys per project, team members, data retention) and three features (CSV/PDF export, live event feed, spike alerts); numbers from the product spec are starting values |  | Yes |  |
| Email provider | Resend (free tier about 3,000/month, 100/day) from Phase 1 for invites; Mailpit locally; swappable email interface | Brevo, Amazon SES, Mailgun, Postmark | Yes | Real delivery needs a domain with SPF/DKIM set up in Resend. |

## Phases

| Phase | Name | Goal | Deliverables | Status | Notes |
|---|---|---|---|---|---|
| 0 | Foundations | Decide the shape before writing features | Decision log with no core TBDs; monorepo; event schema file; plan limits written down; ERD; contracts for POST /events and the main API; Docker Compose (Postgres, Redis, RabbitMQ with management UI, Mailpit) with health checks and volumes; role bootstrap script; one-off migrate service (node-pg-migrate); walking skeleton (an empty service each for gate, worker, API and dashboard, with a test message from the gate reaching the worker's log); CI skeleton; README outline | Done | Build steps 1 to 5 are written, and a test message from the gate reaching the worker's log was confirmed on 2026-12-03. The POST /events contract and event schema are written (docs/contracts/post-events.md). The main API contract is written too (docs/contracts/api.md). The ERD is written (docs/erd.md). CI had its first green run on 2026-12-07. |
| 1 | Identity and tenancy | Users, orgs, safe data separation | Access and refresh tokens in httpOnly cookies (15 minutes and 7 days), email verification and password reset, organizations, memberships, RBAC (Owner/Admin/Member), email-token invites sent through Resend (Mailpit in development), per-project API keys, org switcher shell in Next.js | Not started | The first real tenancy migration drops the throwaway rls_probe table. |
| 2 | Ingestion pipeline | Events flow in reliably | Go POST /events, API-key check, payload validation, queue, worker storing raw events with dedupe, health endpoints, test event sender, load-test baseline | Not started | Replaces the skeleton's POST /test-message and skeleton.test queue with POST /events and the real events queue (retry limit, dead-letter queue). Adds the contract test between Go and Node. |
| 3 | Rollups and dashboard | Turn events into insight | Hourly rollup table (daily and longer buckets are summed from it at read time), query API, charts (volume, top events, active users), Redis cache, loading/error/empty states | Not started |  |
| 4 | Plans and billing | Make limits real | Razorpay test mode, Free and Pro tiers, idempotent webhooks, usage metering, per-tenant rate limiting, paywall and limit UI, CSV/PDF export | Not started |  |
| 5 | Observability and delivery | Run it like a service | Structured JSON logs with request IDs, /metrics, Prometheus + Grafana, GitHub Actions (lint, test, build, push, deploy), live deployment on a Hostinger VPS (SSH keys only, firewall, HTTPS via reverse proxy, Postgres backups with a tested restore, CI deploy over SSH) | Not started | A CI skeleton already exists from Phase 0 (path-filtered jobs, builds, database bootstrap and migrate check, full-stack smoke test). This phase adds lint, tests, image push, deploy and Docker layer caching. |
| 6 | Stretch | Portfolio polish | Realtime live feed, Slack/webhook spike alert, k3d manifests with autoscaler demo, optional TypeScript SDK (init, track, flush), README finished as architecture doc and runbook | Not started |  |

## Phase 0 checklist

Phase 0 is complete: every deliverable below is done. The skeleton run was confirmed on 2026-12-03: a test message sent to the gate appeared in the worker's log.

| Deliverable | Status | Notes |
|---|---|---|
| Decision log with no core TBDs | Done | Only Kubernetes is open (optional, Phase 6). |
| Monorepo | Done | pnpm workspaces; services/, packages/, migrations/, infra/postgres/, docs/. |
| Event schema file | Done | packages/event-schema/event.schema.json: four required fields, snake_case rules, property limits. Checked against sample events. |
| Plan limits written down | Done (v1) | See the product spec. The event size and property limits are fixed for every plan in the POST /events contract. |
| ERD | Done | docs/erd.md: Mermaid diagram, table notes, RLS policies, the gate key cache, two open points. |
| Contract: POST /events | Done | docs/contracts/post-events.md: single and batch endpoints, errors, limits. |
| Contract: main API | Done | docs/contracts/api.md: conventions, auth, roles, endpoint list, error codes. Billing, export, live feed and alerts get bodies in their phases. |
| Docker Compose | Done | Postgres 18, Redis 7, RabbitMQ 4 with management UI, Mailpit; health checks and volumes. Running. |
| Role bootstrap and migrate service | Done | Run through Compose; infra/postgres/verify.sql passes (grants and RLS). |
| Walking skeleton | Done | Gate (Go), worker (Node), API (NestJS), dashboard (Next.js). Gate to RabbitMQ to worker confirmed on 2026-12-03; the worker also recovered after RabbitMQ went away. |
| CI skeleton | Done | .github/workflows/ci.yml. First green run on 2026-12-07. Pull requests run only the jobs their files affect; pushes to main run everything. |
| README outline | Done | Root README plus a README in each service, package, migrations/ and infra/postgres/. |

## Build notes (Phase 0)

Implementation defaults chosen while building. They are not decisions; change them freely.

- Versions: Postgres 18, Redis 7 (append-only persistence), RabbitMQ 4 with the management plugin, Mailpit (pin the version before deploying), Go 1.24, Node 22, Next.js 16, NestJS 12, TypeScript 7.
- All host ports are bound to 127.0.0.1 only. Host ports are set in .env (for example POSTGRES_PORT).
- The skeleton queue is skeleton.test and the throwaway gate route is POST /test-message. The real events queue is declared in Phase 2 with its dead-letter setup, so the two do not clash.
- rls_probe is a throwaway table that exists only to prove grants and RLS; drop it in Phase 1.
- Docker builds on a slow or flaky connection: a root .npmrc limits pnpm's parallel downloads and raises retries and timeouts, the Dockerfiles keep pnpm's package store in a BuildKit cache mount, and images are best built one at a time.
- scripts/dev.sh builds the images one at a time and pulls the base images first (docker compose up --build builds in parallel and can fail on a slow connection). The repo has a .gitattributes that keeps every text file as LF; CRLF files break shell scripts inside containers and fail the gofmt check.
- On pull requests, CI path-filters by service (pushes to main and manual runs run everything): a change to one service builds only that service, while shared files (lockfile, root config, packages/) rebuild all Node services.