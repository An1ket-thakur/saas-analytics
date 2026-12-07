# Contract: POST /events and POST /events/batch

Served by the Go ingestion gate. The event rules live in `packages/event-schema/event.schema.json`; this document covers everything around them: auth, limits, responses and errors.

## Conventions

- JSON in and out, UTF-8, `Content-Type: application/json`.
- All names are snake_case: fields, property keys, event names and error codes.
- Numbers are sent as strings. In `properties`, a number (decimal, money, large integer) is a string such as `"19.99"`. The platform treats property values as opaque text and never does math on them. Plain JSON numbers are used only for counts in responses.
- Time is UTC, as an RFC 3339 string ending in `Z`, for example `2026-12-04T10:40:00Z`.
- The project is identified by the API key. The body never carries a project or org id.

## Authentication

```
Authorization: Bearer <api_key>
```

A missing, unknown or revoked key returns 401. The gate reads key and plan data from a Redis cache that the API keeps current: entries are written when a key is created or the plan changes, deleted when a key is revoked, and do not expire (see `docs/erd.md`).

## Event

| Field | Required | Rule |
|---|---|---|
| `event_id` | yes | 1 to 64 characters of `A-Z a-z 0-9 _ -`. Chosen by the client. Dedupe key (with project and event timestamp). |
| `user_id` | yes | String, 1 to 128 characters. Send an opaque id, not an email address. |
| `event_name` | yes | snake_case, `^[a-z][a-z0-9_]{0,63}$`. Open names; new names join the event catalog. |
| `timestamp` | yes | RFC 3339 UTC with `Z`. Not older than 7 days, not more than 1 day in the future. |
| `properties` | no | Flat object, up to 20 keys. Keys snake_case, 1 to 64 characters. Values are strings (up to 256 characters) or booleans. No numbers, nulls, arrays or nested objects. |

Any other top-level field is rejected (`unknown_field`). A serialized event may not exceed 8 KB.

## POST /events

One event per request.

```
POST /events
Authorization: Bearer <api_key>
Content-Type: application/json

{
  "event_id": "evt_01JEXAMPLE",
  "event_name": "workout_completed",
  "user_id": "user_123",
  "timestamp": "2026-12-04T10:40:00Z",
  "properties": { "duration_minutes": "42", "plan_type": "pro" }
}
```

Success:

```
202 Accepted
{ "event_id": "evt_01JEXAMPLE" }
```

202 means the event passed validation and RabbitMQ confirmed the publish. It does not mean the event is stored yet; the worker stores it afterwards. Request body limit: 16 KB.

## POST /events/batch

Many events in one request.

```
POST /events/batch
{ "events": [ { ...event }, { ...event } ] }
```

Success:

```
202 Accepted
{ "accepted": 2 }
```

- Validation is all-or-nothing. If any event is invalid, the whole request returns 422 and nothing is queued.
- Rate limit and monthly quota count events, not requests. If the batch would push the org over its rate or quota, the whole batch is rejected (429 or 403).
- `events` must hold at least 1 event and no more than the plan's batch size: Free 10, Pro 100. A larger batch returns 422 `batch_too_large`.
- Request body limit: 256 KB. Each event still obeys the 8 KB limit.

## Errors

Every error uses one shape:

```
{
  "error": {
    "code": "validation_failed",
    "message": "One or more fields are invalid.",
    "details": [
      { "index": 2, "field": "event_name", "code": "invalid_format" }
    ]
  }
}
```

`details` appears only for 422. `index` appears only for batch requests (position in `events`, starting at 0).

| Status | `error.code` | When |
|---|---|---|
| 400 | `invalid_json` | The body is not parseable JSON. |
| 401 | `invalid_api_key` | Missing, unknown or revoked key. |
| 403 | `quota_exceeded` | The monthly event cap for the current cycle is reached. Not retryable until the cycle resets or the plan changes. |
| 403 | `event_name_limit_reached` | A new event name would exceed the plan's distinct-name cap (Free 50, Pro 500). |
| 413 | `payload_too_large` | Request body over its limit. |
| 415 | `unsupported_media_type` | Content-Type is not `application/json`. |
| 422 | `validation_failed` | A field breaks a rule; see `details`. |
| 422 | `batch_too_large` | More events than the plan's batch size. |
| 429 | `rate_limited` | Over the plan's events-per-second limit. Sends a `Retry-After` header (seconds). |
| 503 | `queue_unavailable` | RabbitMQ is down or did not confirm. Nothing was accepted. Safe to retry. |

`details[].code` values for 422: `missing_field`, `unknown_field`, `invalid_type`, `invalid_format`, `too_long`, `too_many_properties`, `event_too_large`, `timestamp_too_old`, `timestamp_too_new`, `empty_batch`.

## Retries and duplicates

- Delivery is at-least-once, and the worker dedupes on `event_id`. Resending an event with the same `event_id` and `timestamp` is safe and also returns 202; it is counted once.
- Retry on 429 (after `Retry-After`) and 503. Do not retry 4xx errors without fixing the request. 403 `quota_exceeded` will keep failing until the cycle resets or the org upgrades.

## Limits at a glance

| Limit | Value |
|---|---|
| Body, POST /events | 16 KB |
| Body, POST /events/batch | 256 KB |
| One event, serialized | 8 KB |
| Properties per event | 20 |
| Property key | 1 to 64 characters, snake_case |
| Property value | string up to 256 characters, or boolean |
| Events per batch | Free 10, Pro 100 |
| Timestamp window | 7 days back, 1 day ahead |
| Events per second, per month, distinct names | From the plan (see the product spec) |

## Open for Phase 2

- How the gate counts distinct event names per project (a Redis set, reconciled with the catalog) is settled when the gate is built.
- The exact 429 token-bucket behaviour for a batch that is larger than the remaining allowance (this contract says reject the whole batch).