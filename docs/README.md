# docs

| File | What it holds |
|---|---|
| `plan.md` | architecture, event lifecycle, the Phase 0 decision table, phases and the Phase 0 checklist |
| `erd.md` | the database design: diagram, tables, row-level security, open points |
| `contracts/post-events.md` | the `POST /events` and `POST /events/batch` contract: fields, limits, responses, error codes |
| `contracts/api.md` | the main API contract: conventions, cookie auth, roles, endpoints, error codes |
| `product-spec.md` | event model, metrics, Free vs Pro plans, how each design decision works |

## Source of truth

The decisions in `plan.md` are what the code follows. When a decision changes, edit it here in the same commit as the code that changes. If you also keep a planning copy elsewhere, update it from this file.