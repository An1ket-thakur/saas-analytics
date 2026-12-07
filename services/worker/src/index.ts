import amqp from "amqplib";

// Walking skeleton: consume the gate's test message from RabbitMQ and log it.
// Phase 2 replaces this with the real event consumer (batch insert, dedupe, rollups).

const QUEUE = "skeleton.test";
const RABBITMQ_URL = process.env.RABBITMQ_URL;

function log(
  level: "info" | "warn" | "error",
  msg: string,
  fields: Record<string, unknown> = {},
): void {
  console.log(
    JSON.stringify({
      time: new Date().toISOString(),
      level,
      service: "worker",
      msg,
      ...fields,
    }),
  );
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

// RabbitMQ may still be starting; retry with capped backoff instead of crashing on the first miss.
async function connectWithRetry(url: string) {
  for (let attempt = 1; ; attempt++) {
    try {
      return await amqp.connect(url);
    } catch (err) {
      const delayMs = Math.min(1000 * 2 ** (attempt - 1), 10_000);
      log("warn", "rabbitmq not reachable, retrying", {
        attempt,
        delay_ms: delayMs,
        error: String(err),
      });
      await sleep(delayMs);
    }
  }
}

async function main(): Promise<void> {
  if (!RABBITMQ_URL) {
    log("error", "RABBITMQ_URL is not set");
    process.exit(1);
  }

  const conn = await connectWithRetry(RABBITMQ_URL);
  // If the connection drops, exit non-zero and let Compose restart us (simple, visible, correct).
  conn.on("error", (err) =>
    log("error", "rabbitmq connection error", { error: String(err) }),
  );
  conn.on("close", () => {
    log("error", "rabbitmq connection closed, exiting");
    process.exit(1);
  });

  const ch = await conn.createChannel();
  await ch.assertQueue(QUEUE, { durable: true });
  await ch.prefetch(10);

  const { consumerTag } = await ch.consume(QUEUE, (msg) => {
    if (msg === null) return; // consumer cancelled by the broker

    let body: unknown;
    try {
      body = JSON.parse(msg.content.toString("utf8"));
    } catch (err) {
      // Poison message: never requeue it or it loops forever. (No dead-letter queue yet: Phase 2.)
      log("error", "malformed message rejected", { error: String(err) });
      ch.nack(msg, false, false);
      return;
    }

    log("info", "message received", { queue: QUEUE, body });
    ch.ack(msg); // ack only after the work (here: logging) is done
  });

  log("info", "worker started", { queue: QUEUE });

  let stopping = false;
  const shutdown = async (signal: string) => {
    if (stopping) return;
    stopping = true;
    log("info", "shutting down", { signal });
    conn.removeAllListeners("close"); // expected close: don't treat it as a crash
    await ch.cancel(consumerTag);
    await ch.close();
    await conn.close();
    process.exit(0);
  };
  process.on("SIGTERM", () => void shutdown("SIGTERM"));
  process.on("SIGINT", () => void shutdown("SIGINT"));
}

main().catch((err) => {
  log("error", "worker failed to start", { error: String(err) });
  process.exit(1);
});
