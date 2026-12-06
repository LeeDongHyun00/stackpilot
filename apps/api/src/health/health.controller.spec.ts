import { ServiceUnavailableException } from '@nestjs/common';
import { DatabaseProbe } from './database.probe.js';
import { HealthController } from './health.controller.js';

function controllerWithDatabase(reachable: boolean): HealthController {
  const probe = {
    isReachable: vi.fn().mockResolvedValue(reachable),
  } as unknown as DatabaseProbe;
  return new HealthController(probe);
}

describe('HealthController', () => {
  it('reports liveness without checking the database', () => {
    const isReachable = vi.fn();
    const probe = { isReachable } as unknown as DatabaseProbe;
    expect(new HealthController(probe).liveness()).toEqual({ status: 'ok' });
    expect(isReachable).not.toHaveBeenCalled();
  });

  it('is ready when the database is reachable', async () => {
    await expect(controllerWithDatabase(true).readiness()).resolves.toEqual({
      status: 'ok',
      checks: { database: 'up' },
    });
  });

  it('responds 503 with the failing check when the database is unreachable', async () => {
    const error = await controllerWithDatabase(false)
      .readiness()
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ServiceUnavailableException);
    expect((error as ServiceUnavailableException).getResponse()).toEqual({
      status: 'unavailable',
      checks: { database: 'down' },
    });
  });
});
