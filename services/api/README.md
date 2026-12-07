# api (NestJS)

The control plane: auth, organizations, RBAC, invites, billing and dashboard queries.

## Status

Walking skeleton: one controller, `GET /health` returning `{"status":"ok"}`. It does not touch the database yet.

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `3001` | port to listen on (binds `0.0.0.0`) |

## Planned design

- Drizzle ORM for queries only, with table definitions from `packages/db-schema`. No drizzle-kit.
- Connects to Postgres as `api_app`, so row-level security applies. It never connects as the owner and never runs migrations.
- One helper sets the current org per transaction (`set_config('app.current_org_id', ..., true)`); a connection is shared by all orgs.
- Access and refresh tokens in httpOnly cookies, rotating refresh token.

## Build and run

```bash
pnpm install
pnpm --filter @analytics/api build
pnpm --filter @analytics/api start          # node dist/main.js
curl localhost:3001/health
```

`pnpm --filter @analytics/api dev` compiles and starts once. For a watch loop, use two terminals:

```bash
pnpm --filter @analytics/api exec tsc -p tsconfig.json --watch
pnpm --filter @analytics/api exec node --watch dist/main.js
```

Or with the rest of the stack: `docker compose up -d --build api`.

## Notes

- Built with plain `tsc` on TypeScript 7, not the Nest CLI (the CLI needs the TypeScript compiler API, which 7.0 does not ship). Decorators need `experimentalDecorators` and `emitDecoratorMetadata`, which are set in `tsconfig.json`.
- Do not run it through `tsx`: esbuild does not emit decorator metadata, which Nest's dependency injection relies on.

## Later

Readiness check (database reachable), auth, orgs and RBAC, billing and Razorpay webhooks, email through a swappable interface (Mailpit locally, Resend in production), `/metrics`.