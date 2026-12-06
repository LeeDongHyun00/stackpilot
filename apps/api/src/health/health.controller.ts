import { Controller, Get, ServiceUnavailableException } from '@nestjs/common';
import type { components } from '@stackpilot/contracts';
import { DatabaseProbe } from './database.probe.js';

type LivenessResponse = components['schemas']['LivenessResponse'];
type ReadinessResponse = components['schemas']['ReadinessResponse'];

@Controller()
export class HealthController {
  constructor(private readonly database: DatabaseProbe) {}

  // Liveness must not touch dependencies: a database outage would otherwise make the
  // orchestrator restart every instance, turning a partial outage into a full one.
  @Get('healthz')
  liveness(): LivenessResponse {
    return { status: 'ok' };
  }

  // Readiness covers only our own database. External providers (Vercel, Supabase, ...) are
  // excluded on purpose so a third-party incident never drains our instances from the load balancer.
  @Get('readyz')
  async readiness(): Promise<ReadinessResponse> {
    if (await this.database.isReachable()) {
      return { status: 'ok', checks: { database: 'up' } };
    }
    const body: ReadinessResponse = {
      status: 'unavailable',
      checks: { database: 'down' },
    };
    throw new ServiceUnavailableException(body);
  }
}
