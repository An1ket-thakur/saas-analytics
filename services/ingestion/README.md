# ingestion (Go)

The gate: the only public entry point for customer events. Eventually `POST /events` checks the API key, validates the payload, applies the plan rate limit, publishes to RabbitMQ and replies 202. It has no database access; API keys and plan data will come from a Redis cache.

## Status

Walking skeleton. It publishes a throwaway test message so the path gate, RabbitMQ, worker can be checked end to end. The real `POST /events` arrives in Phase 2.

| Route | Purpose |
|---|---|
| `GET /healthz` | liveness: the process is up |
| `GET /readyz` | readiness: the RabbitMQ connection is up (503 if not) |
| `POST /test-message` | throwaway: publishes a JSON message to the `skeleton.test` queue and replies 202 only after the broker confirms it; 503 if it cannot |

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `RABBITMQ_URL` | required | e.g. `amqp://analytics:<password>@rabbitmq:5672/` (use letters and digits in the password) |
| `LISTEN_ADDR` | `:8080` | address to listen on |

## Behaviour worth knowing

- Publisher confirms are on: a 202 means RabbitMQ accepted the message, never just that we tried.
- If RabbitMQ is down the gate stays up, `/readyz` returns 503 and publishes return 503. It reconnects on its own.
- Logs are JSON on stdout. The cause of a failed publish goes to the log, not to the response.
- The queue is declared durable and messages are persistent.

## Run

```bash
cd services/ingestion
go mod tidy                       # first time: creates go.sum
RABBITMQ_URL=amqp://analytics:<password>@localhost:5672/ LISTEN_ADDR=127.0.0.1:8080 go run .
curl -X POST localhost:8080/test-message
```

Or with the rest of the stack: `docker compose up -d --build gate`.

## Checks

`gofmt -l .`, `go vet ./...`, `go build ./...`, `go test ./...` (no tests yet). CI runs the same.

## Later

`POST /events` and `POST /events/batch` (see `docs/contracts/post-events.md`): auth, schema validation against `packages/event-schema`, rate limits, the real `events` queue with dead-letter handling, `/metrics`.