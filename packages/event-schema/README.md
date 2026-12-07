# event-schema

The event contract as a language-neutral JSON Schema (`event.schema.json`). The Go gate and the Node worker both check against it, and a contract test (Phase 2) will keep them in agreement. The full request and response rules are in `docs/contracts/post-events.md`.

## The event

All names are snake_case.

| Field | Required | Rule |
|---|---|---|
| `event_id` | yes | 1 to 64 characters of `A-Z a-z 0-9 _ -` |
| `user_id` | yes | string, 1 to 128 characters |
| `event_name` | yes | `^[a-z][a-z0-9_]{0,63}$` |
| `timestamp` | yes | RFC 3339 UTC ending in `Z` |
| `properties` | no | flat object, up to 20 keys; values are strings (up to 256 characters) or booleans |

Numbers are sent as strings, so a property such as `"19.99"` keeps its exact digits. Any other top-level field is rejected.

## What the schema cannot express

The gate enforces these in code: the timestamp window (reject older than 7 days or more than 1 day ahead), the 8 KB size of a serialized event, the request body limits, and the batch size per plan.

## Usage

Not wired in yet. Later: the gate validates incoming requests against this file, and the worker validates queue messages.