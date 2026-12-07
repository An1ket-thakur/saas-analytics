# Product spec: events, metrics, plans (companion to the plan)

Last updated: 2026-12-07.

Status key: Decided = settled; the code follows it. Recommended = suggested, not yet confirmed. Example = placeholder number to be replaced. Open = not decided. The decision table with status for every item is in the plan.

## Event model (Decided)

- Customer apps may send any event name. No registration step before sending.
- The system builds an event catalog automatically: each new event name is recorded with first seen, last seen, and count. The catalog powers the "top events" chart and an event list page.
- Fixed event envelope, all snake_case: `event_id`, `user_id`, `event_name` and `timestamp` (UTC) are required; `properties` is an optional flat object. The JSON Schema is in `packages/event-schema`, and the full rules are in `docs/contracts/post-events.md`.
- Numbers are sent as strings. Property values are strings or booleans; the platform never does math on them, and strings avoid float rounding and big-integer loss.
- Guardrails at the Go gate: name format and length, 8 KB per event, 20 properties per event, request body limits, and a cap on distinct event names per project (the cap is part of plan limits).
- Rollups aggregate only on fixed fields (project, event name, time bucket, user id), never on arbitrary properties.
- A strict "reject events not in the registry" mode is a possible later stretch, not in the MVP.
- Delivery is at-least-once (Decided); the worker dedupes on `event_id`.

## Sending data in

- No SDK required. Customers call `POST /events` over HTTP with an API key.
- Two endpoints: `POST /events` for one event and `POST /events/batch` for several (Free 10 per request, Pro 100). Batches are all-or-nothing, and rate and quota count events, not requests.
- Walking skeleton (Phase 0): the gate has a throwaway `POST /test-message` that publishes a test message to the `skeleton.test` queue, which the worker logs. Phase 2 replaces it with `POST /events` and the real events queue.
- Test event sender (script or button): useful early, around Phase 2. A load generator for the Phase 2 baseline, run from your own machine, not the VPS.
- Demo app: optional. If it runs in a browser, do not put the project API key in frontend code; send from the demo's own backend. A write-only key type for browser use is worth deciding when designing API keys in Phase 1.
- Optional TypeScript SDK (`init`, `track`, `flush`) in the Phase 6 stretch (Decided as optional).

## Metrics

Customer metrics (from events):

| Metric | Source | Phase |
|---|---|---|
| Event volume over time | Count per hour or day | 3 |
| Top events | Count per event_name in a range | 3 |
| Active users | Distinct user_id per day, week, month | 3 |
| Events per user | Event count divided by active users | 3 |
| Usage this billing period | Total events per org this cycle vs plan cap | 4 |
| Breakdown by a property | Group by one chosen property | Stretch |
| Funnels and retention | Ordered sequences, return visits | Out of scope |

Design point: active users cannot be computed by adding hourly distinct counts. Keep a small daily table of (project, day, user_id) and count distinct from it. Approximate counting such as HyperLogLog is an option if it grows too large.

Platform metrics (exposed via /metrics for Prometheus and Grafana, not from events): request rate, latency and error rate for ingestion and API; queue depth and message wait time; events accepted vs rejected by reason (401, 422, 429, quota); worker throughput and duplicates skipped.

## Plans: Free vs Pro

Decided: the v1 selection marked Yes below is settled, using these numbers as starting values to adjust after the load test and billing work. Rows marked No and TBD are out of v1.

### Usage limits

| Limit | Free | Pro | Effort | In v1? |
|---|---|---|---|---|
| Events per month (per billing cycle) | 10,000 | 1,000,000 | Low | Yes |
| Ingestion rate (events/sec) | 5 | 100 | Low | Yes |
| Events per batch request | 10 | 100 | Low | Yes |
| Distinct event names per project | 50 | 500 | Low | Yes |
| Projects per org | 2 | 10 | Low | Yes |
| Active API keys per project | 3 | 20 | Low | Yes |
| Team members | 3 | 20 | Low | Yes |
| Data retention (days of raw events) | 7 | 30 | Medium | Yes |
| Dashboard history range (days) | TBD | TBD | Low | No |

Note: the event size (8 KB) and property count (20) are guardrails that apply to every plan, not plan limits. They are set in the `POST /events` contract.

### Features

| Feature | Free | Pro | Effort | In v1? |
|---|---|---|---|---|
| CSV and PDF export | No | Yes | Low | Yes |
| Live event feed | No | Yes | Medium | Yes |
| Spike alerts (Slack / webhook) | No | Yes | Medium | Yes |
| Saved dashboards / custom charts | TBD | TBD | Medium | No |
| Property breakdowns | TBD | TBD | Medium | No |
| Scheduled email reports | TBD | TBD | Medium | No |
| Public / shareable dashboard links | TBD | TBD | Medium | No |
| Custom roles | TBD | TBD | Higher | No |
| Query API (read own data) | TBD | TBD | Medium | No |
| Outbound webhooks | TBD | TBD | Higher | No |

Service-level options (support tier, audit log, uptime promise) are optional extras, none in v1.

The v1 selection above (eight limits, three features) is Decided; the full tracking sheet is the workbook `saas-plans-and-features.xlsx`.

### How plans are shown

- Billing settings page: current plan, usage bar ("7,420 of 10,000 events this cycle"), reset date, upgrade or cancel.
- Dashboard header: plan badge, and a warning banner past about 80 percent usage.
- Locked features (such as export on Free) show a lock and upgrade prompt.
- Limit reached: a clear banner that events are being rejected, with an upgrade button.
- API responses: 429 for too fast, and a distinct 403 `quota_exceeded` error for the monthly cap.

### How plans work underneath

- Plan limits are stored as data (a plans table), not hard-coded.
- The plan lives against the org; the Razorpay webhook updates it after payment or cancellation.
- The ingestion service reads the plan from a Redis cache, so it does not hit Postgres per event.
- Decided: when a Free org hits its cap, reject new events with a clear error rather than accepting and hiding old data. Rejection must never be silent.

## Design decisions (Phase 0), how each works

- Billing period (Decided): anniversary-based. The org stores an anchor date (its signup date). Each cycle runs from the anchor day to the next, so signing up on 1 Dec gives the next cycle on 1 Jan. If the anchor day does not exist in a month (the 31st), the cycle ends on that month's last day. Boundaries are midnight UTC so they align with hourly rollups. The quota counter is keyed by org and cycle, so a reset is simply a new key. Decided: the cycle restarts on the date the org changes plan (for example upgrades to Pro), so usage and Razorpay billing line up.
- Quota counting (Decided): each accepted, stored event counts once after dedupe; rejected events do not count. The gate keeps a fast Redis counter; rollups are the source of truth, with a periodic reconcile.
- Events table layout (Decided): range partitioning by day (UTC) on the event's own timestamp, partitioned from the start because a plain table cannot be converted in place later. A unique rule on a partitioned table must include the partition column, so the dedupe key is project, event_id and event timestamp; the gate rejects timestamps that are too old or too far in the future. Dropping a partition deletes a whole day instantly. Because Free and Pro have different retention, drop partitions at the longest retention (30 days) and enforce Free's 7 days when reading. The gate rejects timestamps older than 7 days or more than 1 day in the future. A scheduled job creates partitions 3 days ahead, which leaves buffer if a run fails. There is no default partition, so a missing partition fails loudly instead of hiding a broken job. These values are the starting defaults; revisit them after the Phase 2 baseline.
- Rollup updates (Decided): one rollup row per org, project, event name and hour holds a count. For each batch, in a single transaction, the worker inserts the raw events ignoring duplicates and learns which were new, counts only the new ones by hour and event name, adds those counts to the rollup rows, and records new users (daily active users table) and new event names (catalog). If the transaction fails nothing is written; redelivered messages find no new rows, so counts never double.
- RLS context (Decided): the API starts each transaction by setting the current org for that transaction only, with `set_config('app.current_org_id', <org uuid>, true)`, and each policy compares the row's org_id to the SQL function `app_current_org_id()`. The setting expires when the transaction ends, so a pooled connection cannot carry one tenant's value into another request; one shared pool serves all orgs. When the setting is missing the function returns NULL, which matches no rows. Wrap the call in one NestJS helper.
- Database roles and migrations (Decided): `postgres` is used only to bootstrap the database and roles, by a one-off, idempotent `db-bootstrap` service. A non-superuser `app_owner` owns all objects and runs migrations. `api_app` is subject to RLS. `worker_app` is exempt from RLS and has rights only on the tables it writes. The table owner is exempt from RLS (FORCE ROW LEVEL SECURITY is not used), which is why the API never connects as the owner. The ingestion service has no database access. Migrations are hand-written, versioned SQL files applied by node-pg-migrate in a separate one-off migrate step (never at service startup). They include grants and default privileges: `api_app` gets table and sequence rights on new tables by default, while `worker_app` gets nothing by default and each migration grants it only the tables it writes. `infra/postgres/verify.sql` proves the grants and RLS behaviour.
- Query layer and migration tooling (Decided): Drizzle ORM for queries only, with no drizzle-kit. The SQL migration files are the source of truth, and the table definitions in the shared schema package (used by the API and the worker) are written by hand to match them. Recommended: a small CI test that compares the definitions against a freshly migrated database to catch drift. The partitioned events parent table is defined by hand; the daily partition child tables are not defined in the schema.
- Worker language (Decided): Node.js. The event contract is a language-neutral schema file in the monorepo, checked by both the Go gate and the Node worker, with a contract test.
- RabbitMQ setup (Decided): durable queue, publisher confirms before the gate replies 202, consumer acks after the transaction commits, a retry limit, and a dead-letter queue for bad messages. Messages are JSON checked against a shared schema file.
- API keys (Decided): a short readable prefix plus a random secret; only a hash is stored; shown once. The API writes each key's data and plan limits to Redis when a key is created or the plan changes and deletes the entry when a key is revoked; entries do not expire, and the API rebuilds the cache from Postgres at startup. The gate never touches the database (see `docs/erd.md`).
- Login and tokens (Decided): a short-lived access token (15 minutes) plus a refresh token (7 days), both in httpOnly cookies, with the refresh token rotated on use. Cookies need SameSite and protection on state-changing requests.
- Event ID (Decided): required from the client; events without one get 422. Dedupe depends on it.
- Event API (Decided): snake_case everywhere; required `event_id`, `user_id`, `event_name`, `timestamp`; numbers sent as strings; unknown fields rejected; quota exceeded is 403 and rate limited is 429. See `docs/contracts/post-events.md`.
- Timestamps (Decided): everything is stored in UTC, both the client event time and the server received time. The dashboard converts to the viewer's time zone for display. UTC hourly buckets do not line up with IST days (IST is +5:30); this is a known trade-off.
- ID format (Decided): time-ordered UUIDs (UUIDv7) for entity tables; events keyed by project, event_id and event timestamp; rollups by natural keys.
- Load target (Decided): design for 300 events/sec sustained and 1,000/sec bursts, then adjust after the Phase 2 baseline.
- Email (Decided): Resend for real delivery from Phase 1 (invites need it), Mailpit as the local mail catcher in development, and a small email interface in the API so the provider can be swapped. Real delivery needs a domain with SPF/DKIM set up in Resend; until then use Resend's test sender or Mailpit.
- Tooling (Decided): pnpm workspaces for the monorepo; TypeScript 7 across the Node services with the NestJS API built by plain tsc (no Nest CLI, since the CLI needs a compiler API that TypeScript 7.0 does not ship); the plan and this spec live in the repo under docs/.

Still open: Kubernetes (optional, Phase 6 only). The `POST /events` contract is settled in `docs/contracts/post-events.md`.

## Other app features (from the original spec)

- Accounts and teams: access and refresh tokens (15 minutes and 7 days), email verification, password reset, organizations, org switcher, roles (Owner, Admin, Member), email-token invites, members page.
- Sending data: per-project API keys with create, revoke, show-once; per-tenant rate limiting by plan; clear limit-reached errors.
- Dashboard: loading, error and empty states; responsive layout.
- Billing screens: billing settings, paywall and limit-reached states.
- Reports and alerts: CSV/PDF export, live feed, spike alerts (some stretch).
- Operations: health and readiness endpoints, structured JSON logs with request IDs, Prometheus and Grafana, CI/CD, deployment, README as architecture doc and runbook.
- Not in the original spec, worth considering: test event sender (suggested early), data retention job, event catalog page, audit log (optional).