# ERD: database design

The tables the migrations will create, drawn from the plan, the product spec and the two contracts. Migrations are the source of truth; this document shows the shape they follow. The diagram is Mermaid, so GitHub renders it.

## Diagram

```mermaid
erDiagram
    users ||--o{ memberships : "belongs to orgs via"
    users ||--o{ refresh_tokens : has
    users ||--o{ email_tokens : has
    orgs ||--o{ memberships : has
    orgs ||--o{ invites : has
    orgs ||--o{ projects : has
    orgs ||--o{ subscriptions : has
    plans ||--o{ orgs : "sets limits for"
    projects ||--o{ api_keys : has
    projects ||--o{ event_names : catalogs
    projects ||--o{ events : receives
    projects ||--o{ rollup_hourly : aggregates
    projects ||--o{ daily_active_users : tracks

    users {
        uuid id PK
        citext email UK
        text name
        text password_hash
        timestamptz email_verified_at
        timestamptz created_at
    }
    email_tokens {
        uuid id PK
        uuid user_id FK
        email_token_purpose purpose "verify_email or password_reset"
        text token_hash UK
        timestamptz expires_at
        timestamptz used_at
        timestamptz created_at
    }
    refresh_tokens {
        uuid id PK
        uuid user_id FK
        uuid family_id
        text token_hash UK
        timestamptz expires_at
        timestamptz revoked_at
        timestamptz created_at
    }
    plans {
        text code PK "free or pro"
        text name
        bigint events_per_month
        int events_per_second
        int events_per_batch
        int event_names_per_project
        int projects_per_org
        int api_keys_per_project
        int team_members
        int retention_days
        boolean export_enabled
        boolean live_feed_enabled
        boolean spike_alerts_enabled
    }
    orgs {
        uuid id PK
        text name
        text plan_code FK
        date billing_anchor_date
        timestamptz created_at
    }
    memberships {
        uuid org_id PK,FK
        uuid user_id PK,FK
        org_role role "owner admin member"
        timestamptz created_at
    }
    invites {
        uuid id PK
        uuid org_id FK
        citext email
        org_role role
        text token_hash UK
        uuid invited_by FK
        timestamptz expires_at
        timestamptz accepted_at
        timestamptz revoked_at
        timestamptz created_at
    }
    projects {
        uuid id PK
        uuid org_id FK
        text name
        timestamptz created_at
    }
    api_keys {
        uuid id PK
        uuid org_id FK
        uuid project_id FK
        text name
        text prefix UK
        text secret_hash
        timestamptz created_at
        timestamptz last_used_at
        timestamptz revoked_at
    }
    subscriptions {
        uuid id PK
        uuid org_id FK
        text razorpay_subscription_id UK
        text plan_code FK
        subscription_status status
        timestamptz current_period_end
        timestamptz created_at
        timestamptz cancelled_at
    }
    billing_webhook_events {
        text razorpay_event_id PK
        text event_type
        jsonb payload
        timestamptz received_at
        timestamptz processed_at
    }
    event_names {
        uuid org_id
        uuid project_id PK
        text event_name PK
        timestamptz first_seen_at
        timestamptz last_seen_at
        bigint event_count
    }
    events {
        uuid org_id
        uuid project_id PK
        text event_id PK
        timestamptz event_timestamp PK
        timestamptz received_at
        text user_id
        text event_name
        jsonb properties
    }
    rollup_hourly {
        uuid org_id
        uuid project_id PK
        text event_name PK
        timestamptz hour_start PK
        bigint event_count
    }
    daily_active_users {
        uuid org_id
        uuid project_id PK
        date day PK
        text user_id PK
    }
```

Lines from `projects` to `events`, `event_names`, `rollup_hourly` and `daily_active_users` show logical relationships only; those tables have no database foreign keys (see below). `billing_webhook_events` has no relationship line: a webhook arrives before the org is known, so it is a standalone dedupe table.

## Tables

| Table | Holds | Written by | Notes |
|---|---|---|---|
| `users` | Accounts | API | Email is case-insensitive (`citext`) and unique. Password stored hashed. `email_verified_at` is null until verified. |
| `email_tokens` | Email verification and password reset tokens | API | Only a hash is stored. Single use. Valid for 24 hours (verification) or 1 hour (reset). A new reset token invalidates earlier ones. |
| `refresh_tokens` | One row per issued refresh token | API | Only a hash is stored. `family_id` groups a rotation chain; reuse of a rotated token revokes the whole family. |
| `plans` | Limits and features per plan, as data | Migrations | Two rows: `free` and `pro`. Columns match the plan limits in the product spec. Changing a limit is an update, not a deploy. |
| `orgs` | Tenants | API | `plan_code` is the current plan. `billing_anchor_date` is the signup date, reset to the upgrade date when the plan changes. Cycle boundaries are computed from it. |
| `memberships` | Which user has which role in which org | API | Primary key (`org_id`, `user_id`). One role per user per org. |
| `invites` | Pending and finished invites | API | Token stored hashed. Single use, 7 days. Counts toward the member limit while pending. |
| `projects` | A customer's event streams | API | Project delete removes keys and data. |
| `api_keys` | Per-project keys | API | Only a hash of the secret is stored; `prefix` is shown in lists. Revoked keys stay as rows (history) and do not count toward the limit. |
| `subscriptions` | Razorpay subscription state | API (webhook handler) | The current plan on `orgs` is updated from here. |
| `billing_webhook_events` | Razorpay event ids already handled | API (webhook handler) | Primary key is Razorpay's event id, so a repeated delivery fails the insert and is skipped. |
| `event_names` | The event catalog | Worker | Powers top events and the event list. The row count per project is what the distinct-name cap checks. |
| `events` | Raw events | Worker | Partitioned by day on `event_timestamp`. See below. |
| `rollup_hourly` | Events per project, event name and hour | Worker | The source for volume, top events and usage. |
| `daily_active_users` | One row per project, day and user | Worker | Distinct counts for day, week and month come from here. |

## The events table

- Range-partitioned by day (UTC) on `event_timestamp`, created 3 days ahead, dropped at 30 days, no default partition.
- Primary key (`project_id`, `event_id`, `event_timestamp`): the dedupe key, and it includes the partition column as Postgres requires.
- `received_at` is set by the server. `org_id` is carried on each row so row-level security can filter it.
- No foreign keys on `events`, `rollup_hourly`, `daily_active_users` or `event_names`. They sit on the hot insert path, and a project or org may be deleted while events are in flight. A background job removes data for deleted projects.
- One index beyond the primary key is worth adding if needed: (`project_id`, `event_timestamp`) for the live feed and export reads. Add it when those features start, not before.

## Rollups

- One hourly table, decided: there is no separate daily table. Daily buckets are summed from hourly rows at read time: UTC days line up exactly with UTC hours, and a 90-day range is at most about 2,160 rows per event name, which is cheap. If a query later proves slow, a daily table can be added without changing the contract.
- Usage for the current cycle is the sum of `event_count` between the cycle start and end for the org. The gate's Redis counter is a fast copy; this sum is the source of truth for the periodic reconcile.
- Weekly and monthly active users are `count(distinct user_id)` over `daily_active_users`, never a sum of daily counts.

## Row-level security

| Policy on | Rule |
|---|---|
| `orgs` | `id = app_current_org_id()` |
| `projects`, `api_keys`, `invites`, `subscriptions`, `event_names`, `events`, `rollup_hourly`, `daily_active_users` | `org_id = app_current_org_id()` |
| `memberships` | `org_id = app_current_org_id()` or `user_id = app_current_user_id()` (see open point 1) |
| `users`, `refresh_tokens`, `email_tokens`, `plans`, `billing_webhook_events` | No org policy. They are not org-scoped. |

`api_app` is subject to these policies and reaches the event tables read-only. `worker_app` bypasses RLS and is granted insert and update on `events`, `rollup_hourly`, `daily_active_users` and `event_names` only. It has no rights on the control-plane tables. Each migration grants its tables explicitly, as set out in the plan.

## Conventions

- Ids are UUIDv7. Entity tables use PostgreSQL 18's built-in `uuidv7()` as the column default, and the application may also supply an id. Primary keys that are natural (`plans.code`, the event tables) are not UUIDs.
- All times are `timestamptz` and hold UTC.
- Roles and statuses are Postgres enums: `org_role` (`owner`, `admin`, `member`), `email_token_purpose` (`verify_email`, `password_reset`) and `subscription_status` (set when billing is built).
- Names are snake_case.
- Plan limits and counts that must never be negative or zero get `CHECK` constraints in the migration.

## Gate key cache

The gate has no database access. It reads each API key's project, org and plan limits from Redis, and the API keeps that cache current:

- The API writes an entry when a key is created, and updates the entries of an org's keys when its plan changes.
- The API deletes the entry when a key is revoked.
- Entries have no expiry. Explicit writes and deletes keep the cache correct.
- On startup the API rebuilds the cache from Postgres.
- A key the gate cannot find in Redis is rejected with 401. Redis persistence (append-only) is on, so a restart of Redis does not empty the cache; if the cache is ever lost, restarting the API rebuilds it.

## Open points

1. **Reads before the org is known.** Listing a user's orgs, and accepting an invite by token, happen before any org id is set. The `memberships` policy above assumes a second transaction setting, `app.current_user_id`, for the first. The invite lookup needs either a narrow security-definer function or its own policy. Decided in Phase 1 with the first tenancy migration.
2. **Project deletion.** Without foreign keys on the event tables, deleting a project leaves its events and rollups until the cleanup job runs. Partitions drop at 30 days anyway; the job mainly removes rollups and the catalog.