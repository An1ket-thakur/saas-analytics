# worker (Node.js)

Consumes events from RabbitMQ. Eventually, in one transaction per batch: insert raw events ignoring duplicates, count only the new ones into hourly and daily rollups, and record new users and event names. It acknowledges messages only after the transaction commits.

## Status

Walking skeleton. It consumes the gate's test message from the `skeleton.test` queue and logs it. The real consumer arrives in Phase 2.

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `RABBITMQ_URL` | required | e.g. `amqp://analytics:<password>@rabbitmq:5672/` (use letters and digits in the password) |

## Behaviour worth knowing

- Starts even if RabbitMQ is not ready yet: retries with a capped backoff.
- A message is acked after it has been logged. A malformed message is rejected without requeue so it cannot loop forever (there is no dead-letter queue yet).
- If the RabbitMQ connection drops, the worker exits non-zero and Compose restarts it.
- Handles SIGTERM: stops consuming, closes the channel and connection, exits 0.
- Logs are JSON on stdout.
- Will connect to Postgres as `worker_app` (exempt from RLS, rights only on its own tables).

## Run

```bash
pnpm install
RABBITMQ_URL=amqp://analytics:<password>@localhost:5672/ pnpm --filter @analytics/worker dev   # tsx watch
pnpm --filter @analytics/worker build && pnpm --filter @analytics/worker start                  # compiled
```

Or with the rest of the stack: `docker compose up -d --build worker`, then `docker compose logs -f worker`.

## Notes

- TypeScript 7 with `module: nodenext` and `types: ["node"]` (see `tsconfig.base.json`).
- amqplib 2 ships its own types; do not add `@types/amqplib`.

## Later

Batch insert with dedupe, rollup updates, daily active users, event catalog, checks against `packages/event-schema`, retry limit and dead-letter queue, `/metrics`.