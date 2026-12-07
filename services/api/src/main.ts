import "reflect-metadata";
import { NestFactory } from "@nestjs/core";
import { AppModule } from "./app.module";

async function bootstrap(): Promise<void> {
  const app = await NestFactory.create(AppModule);
  app.enableShutdownHooks(); // let Nest handle SIGTERM from Docker
  const port = Number(process.env.PORT ?? 3001);
  await app.listen(port, "0.0.0.0");
}

bootstrap().catch((err) => {
  console.error(
    JSON.stringify({
      level: "error",
      service: "api",
      msg: "failed to start",
      error: String(err),
    }),
  );
  process.exit(1);
});
