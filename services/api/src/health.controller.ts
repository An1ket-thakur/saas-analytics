import { Controller, Get } from "@nestjs/common";

@Controller()
export class HealthController {
  // Liveness only for now. A readiness check (database reachable) arrives with the DB layer.
  @Get("health")
  health(): { status: string } {
    return { status: "ok" };
  }
}
