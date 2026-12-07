# dashboard (Next.js)

Charts, the org switcher, billing settings and paywall states. It talks only to the main API, never to the database or the queue.

## Status

Walking skeleton: one placeholder page. Next.js 16 with the App Router (`app/`).

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `3000` | port the server listens on |
| `HOSTNAME` | `0.0.0.0` in Docker | bind address of the standalone server |

## Run

```bash
pnpm install
pnpm --filter @analytics/dashboard dev      # http://localhost:3000
pnpm --filter @analytics/dashboard build
```

Or with the rest of the stack: `docker compose up -d --build dashboard`.

## Notes

- `next.config.ts` sets `output: "standalone"` and `outputFileTracingRoot` to the repo root. This is what lets the Docker image contain a self-contained server in a pnpm monorepo; the server starts at `services/dashboard/server.js` inside the image.
- `next-env.d.ts` and `.next/` are generated and git-ignored. Next may adjust `tsconfig.json` on first build.

## Later

Tailwind CSS, Recharts charts (volume, top events, active users), loading / error / empty states, org switcher, billing and paywall screens.