# Contract: main API

Served by the NestJS API and used by the dashboard. Event ingestion is a separate service with its own contract: `docs/contracts/post-events.md`.

This contract fixes the conventions, the endpoint list, who may call what, and the error codes. Request and response bodies are given for the endpoints the first phases build (identity, tenancy, API keys, dashboard queries, usage). Later endpoints (billing, export, live feed, alerts) list path and purpose only, and get their bodies when their phase starts.

## Conventions

- Base path `/v1`. JSON in and out, UTF-8. All names are snake_case.
- Ids are UUIDv7 strings. Times are UTC RFC 3339 strings ending in `Z`.
- Numbers: counts and limits are plain JSON numbers. Money is a string in minor units (`"99900"` with `"currency": "INR"`), and any value that could exceed 2^53 is a string.
- The org is part of the path: `/v1/orgs/{org_id}/...`. The server keeps no "current org"; the org switcher in the dashboard just changes the id in the path. Every org request checks the caller's membership, then runs its queries in a transaction that sets `app.current_org_id` (row-level security).
- A resource that exists in another org returns 404, not 403, so ids cannot be probed.
- Lists use cursor pagination: `?limit=` (default 50, max 100) and `?cursor=`. Response: `{ "data": [ ... ], "next_cursor": "..." }`, with `next_cursor` null on the last page.
- Errors use the same shape as the ingestion service:

```
{ "error": { "code": "validation_failed", "message": "...", "details": [ { "field": "email", "code": "invalid_format" } ] } }
```

## Authentication

Cookie-based, as decided: a short-lived access token and a rotating refresh token, both in httpOnly cookies.

| Cookie | Lifetime | Notes |
|---|---|---|
| `access_token` | 15 minutes | httpOnly, Secure, SameSite=Lax, path `/` |
| `refresh_token` | 7 days | httpOnly, Secure, SameSite=Lax, path `/v1/auth` only. Rotated on every use |
| `csrf_token` | session | Readable by the dashboard script |

- Every POST, PATCH and DELETE (except signup, login, the email verification and password reset endpoints, and the webhook) must send the `csrf_token` value in an `X-CSRF-Token` header. A missing or wrong value returns 403 `csrf_failed`.
- Using an already-rotated refresh token is treated as theft: every refresh token of that user is revoked and the caller must log in again.
- Login, signup, resend-verification and forgot-password are rate limited per IP and per email (429 `rate_limited`).

## Roles

Owner, Admin and Member. A user has one role per org.

| Action | Owner | Admin | Member |
|---|---|---|---|
| Read dashboards, usage, event names | yes | yes | yes |
| Create and revoke API keys | yes | yes | no |
| Create, edit and delete projects | yes | yes | no |
| Invite and remove members | yes | yes | no |
| Change a member's role | yes | no | no |
| Edit org name | yes | yes | no |
| Billing: view | yes | yes | no |
| Billing: change plan or cancel | yes | no | no |

Rules: an org always keeps at least one Owner; the last Owner cannot leave or be demoted (409 `last_owner`). Admins cannot invite or remove Owners.

Failing the table returns 403 `forbidden`.

## Auth and account

| Method and path | Purpose |
|---|---|
| `POST /v1/auth/signup` | Create a user and their first org. Body: `email`, `password`, `name`, `org_name`. Sets cookies. The org's billing anchor date is today (UTC). |
| `POST /v1/auth/login` | Body: `email`, `password`. Sets cookies. |
| `POST /v1/auth/refresh` | Rotates the refresh token and issues a new access token. |
| `POST /v1/auth/logout` | Revokes the refresh token and clears the cookies. |
| `POST /v1/auth/verify-email` | Body: `token` (from the verification email). Marks the email verified. Needs no login. |
| `POST /v1/auth/resend-verification` | Signed-in users only. Sends a new verification email. Returns 202. |
| `POST /v1/auth/forgot-password` | Body: `email`. Always returns 202, whether or not the account exists, so emails cannot be probed. If it exists, sends a reset email. |
| `POST /v1/auth/reset-password` | Body: `token`, `new_password`. Sets the password and revokes every refresh token of the user, so all devices must log in again. |
| `GET /v1/me` | The user and their memberships. |

`GET /v1/me`:

```
{
  "user": { "id": "...", "email": "a@example.com", "name": "Asha", "email_verified": true },
  "memberships": [
    { "org_id": "...", "org_name": "Acme Fit", "role": "owner", "plan": "free" }
  ]
}
```

Passwords: at least 10 characters, stored hashed.

### Email verification and password reset

- Signup sends a verification email. The link token is random, single use and stored only as a hash; it is valid for 24 hours.
- An unverified user can log in and read dashboards. Until the email is verified, these return 403 `email_not_verified`: creating API keys, inviting members and starting a subscription.
- The reset token works the same way and is valid for 1 hour. Requesting a new one invalidates the previous one.
- A bad, expired or already used token returns 410 `token_invalid`.
- Both emails go through the email interface (Mailpit locally, Resend in production).

## Orgs and members

| Method and path | Role | Purpose |
|---|---|---|
| `GET /v1/orgs` | any | The caller's orgs (same data as `memberships`). |
| `POST /v1/orgs` | any user | Create another org. The caller becomes Owner. |
| `GET /v1/orgs/{org_id}` | member+ | Org details: `id`, `name`, `plan`, `billing_anchor_date`. |
| `PATCH /v1/orgs/{org_id}` | admin+ | Rename. Body: `name`. |
| `GET /v1/orgs/{org_id}/members` | member+ | List members: `user_id`, `email`, `name`, `role`. |
| `PATCH /v1/orgs/{org_id}/members/{user_id}` | owner | Change role. Body: `role`. |
| `DELETE /v1/orgs/{org_id}/members/{user_id}` | admin+ | Remove a member. A member may remove themselves. |

## Invites

| Method and path | Role | Purpose |
|---|---|---|
| `POST /v1/orgs/{org_id}/invites` | admin+ | Body: `email`, `role`. Sends an email through the email interface. Needs a verified email. |
| `GET /v1/orgs/{org_id}/invites` | admin+ | Pending invites. |
| `DELETE /v1/orgs/{org_id}/invites/{invite_id}` | admin+ | Revoke a pending invite. |
| `POST /v1/invites/accept` | signed-in user | Body: `token`. Adds the caller to the org with the invited role. |

- The emailed token is random, single use, valid for 7 days, and stored only as a hash. Accepting does not require the invited email to match the account email, but the invite is marked used.
- If the org is at its plan's member limit, creating an invite returns 403 `member_limit_reached` (Free 3, Pro 20). The count includes pending invites.
- Inviting an email that is already a member returns 409 `already_member`.

## Projects

| Method and path | Role | Purpose |
|---|---|---|
| `GET /v1/orgs/{org_id}/projects` | member+ | List. |
| `POST /v1/orgs/{org_id}/projects` | admin+ | Body: `name`. |
| `GET /v1/orgs/{org_id}/projects/{project_id}` | member+ | One project. |
| `PATCH /v1/orgs/{org_id}/projects/{project_id}` | admin+ | Rename. |
| `DELETE /v1/orgs/{org_id}/projects/{project_id}` | owner | Deletes the project, its keys and its data. |

Creating a project past the plan's limit (Free 2, Pro 10) returns 403 `project_limit_reached`.

## API keys

Keys belong to a project. The secret is shown once.

| Method and path | Role | Purpose |
|---|---|---|
| `POST /v1/orgs/{org_id}/projects/{project_id}/api-keys` | admin+ | Body: `name`. Returns the key once. Needs a verified email. |
| `GET /v1/orgs/{org_id}/projects/{project_id}/api-keys` | admin+ | List without secrets. |
| `DELETE /v1/orgs/{org_id}/projects/{project_id}/api-keys/{key_id}` | admin+ | Revoke. The gate's cache entry is invalidated. |

Each project may hold a limited number of active keys (Free 3, Pro 20); revoked keys do not count. Creating one past the limit returns 403 `api_key_limit_reached`. Free's 3 leaves room to rotate: create the new key, switch over, then revoke the old one.

Create response (the only time `secret` appears):

```
201 Created
{
  "id": "...",
  "name": "production",
  "prefix": "ak_3f9c",
  "secret": "ak_3f9c_<random>",
  "created_at": "2026-12-07T05:50:00Z"
}
```

List items hold `id`, `name`, `prefix`, `created_at`, `last_used_at` and `revoked_at`. Only a hash is stored. The exact key format is fixed when the key table is built (Phase 1); the contract promises a readable prefix plus a random secret.

## Event catalog

| Method and path | Role | Purpose |
|---|---|---|
| `GET /v1/orgs/{org_id}/projects/{project_id}/event-names` | member+ | Event names with `first_seen_at`, `last_seen_at` and `count`. Paginated. |

## Analytics

All analytics endpoints read the pre-aggregated rollups, never the raw events. Common query parameters:

| Parameter | Rule |
|---|---|
| `from`, `to` | RFC 3339 UTC. `to` defaults to now. At most 90 days between them. |
| `granularity` | `hour` or `day` (volume), `day`, `week` or `month` (active users). |
| `event_name` | Optional filter. |

If `from` is older than the plan's retention (Free 7 days, Pro 30 days), the request fails with 422 `range_exceeds_retention`. It is never silently clamped.

| Method and path | Purpose |
|---|---|
| `GET .../projects/{project_id}/analytics/volume` | Event count per bucket. |
| `GET .../projects/{project_id}/analytics/top-events` | Count per `event_name`, highest first. Query: `limit` (default 10, max 50). |
| `GET .../projects/{project_id}/analytics/active-users` | Distinct users per bucket. |
| `GET .../projects/{project_id}/analytics/events-per-user` | Events divided by active users per bucket. |

`.../analytics/volume?from=2026-12-01T00:00:00Z&to=2026-12-07T00:00:00Z&granularity=day`:

```
{
  "granularity": "day",
  "buckets": [
    { "start": "2026-12-01T00:00:00Z", "count": 1280 },
    { "start": "2026-12-02T00:00:00Z", "count": 1311 }
  ]
}
```

Buckets with no events are included with a count of 0, so charts need no gap handling. `events-per-user` returns `value` as a string decimal (for example `"3.25"`), following the rule for non-integers.

## Usage and plan

| Method and path | Role | Purpose |
|---|---|---|
| `GET /v1/plans` | public | The Free and Pro limits and features. |
| `GET /v1/orgs/{org_id}/usage` | member+ | Usage for the current cycle. |

`GET /v1/orgs/{org_id}/usage`:

```
{
  "plan": "free",
  "cycle_start": "2026-12-01T00:00:00Z",
  "cycle_end": "2027-01-01T00:00:00Z",
  "events_used": 7420,
  "events_limit": 10000
}
```

## Billing (Phase 4)

Bodies are written when Phase 4 starts. The paths and rules are fixed now.

| Method and path | Role | Purpose |
|---|---|---|
| `GET /v1/orgs/{org_id}/billing` | admin+ | Plan, subscription status, next charge date. |
| `POST /v1/orgs/{org_id}/billing/subscription` | owner | Start an upgrade to Pro. Returns what the dashboard needs to open Razorpay checkout. The cycle restarts on the upgrade date. Needs a verified email. |
| `DELETE /v1/orgs/{org_id}/billing/subscription` | owner | Cancel. |
| `POST /v1/webhooks/razorpay` | none | Razorpay webhook. Not cookie-authenticated and exempt from CSRF; verified by the `X-Razorpay-Signature` header. Each event is handled once (deduped by Razorpay's event id). Returns 200 for a valid, already-seen event. |

## Later endpoints

Pro features and stretch items. Paths are reserved; bodies come with their phase. On Free these return 403 `feature_not_available`.

- `GET .../projects/{project_id}/exports?format=csv|pdf&...` (Phase 4)
- `GET .../projects/{project_id}/live` (live event feed, server-sent events; Phase 6)
- `.../projects/{project_id}/alert-rules` (spike alerts; Phase 6)

## Operations

| Path | Purpose |
|---|---|
| `GET /health` | Process is up. Returns `{ "status": "ok" }`. |
| `GET /ready` | Database and Redis reachable (Phase 5). |
| `GET /metrics` | Prometheus metrics. Not exposed publicly (Phase 5). |

## Error codes

| Status | `error.code` | When |
|---|---|---|
| 400 | `invalid_json` | Body is not parseable JSON. |
| 401 | `unauthenticated` | No valid access token. The dashboard then tries `/v1/auth/refresh` once. |
| 401 | `invalid_credentials` | Wrong email or password. |
| 403 | `forbidden` | The role may not do this. |
| 403 | `csrf_failed` | Missing or wrong `X-CSRF-Token`. |
| 403 | `email_not_verified` | The action needs a verified email. |
| 403 | `member_limit_reached` | Plan's team size reached. |
| 403 | `project_limit_reached` | Plan's project count reached. |
| 403 | `api_key_limit_reached` | Plan's active key count for the project reached. |
| 403 | `feature_not_available` | The plan does not include this feature. |
| 404 | `not_found` | Missing, or belongs to another org. |
| 409 | `last_owner` | Would leave the org with no Owner. |
| 409 | `already_member` | The email is already in the org. |
| 409 | `email_taken` | Signup with an email that already has an account. |
| 410 | `invite_expired` | Invite token is expired, used or revoked. |
| 410 | `token_invalid` | Verification or reset token is unknown, expired or already used. |
| 422 | `validation_failed` | A field breaks a rule; see `details`. |
| 422 | `range_exceeds_retention` | Analytics range reaches past the plan's retention. |
| 429 | `rate_limited` | Too many login or signup attempts. Sends `Retry-After`. |

## Open

- The exact API key, invite and email token formats, and the cookie `Domain` setting for the VPS, are settled when they are built.