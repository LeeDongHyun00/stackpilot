import type { PgPool } from '../database/database.module.js';
import { DatabaseProbe } from './database.probe.js';

describe('DatabaseProbe', () => {
  it('is reachable when a trivial query succeeds', async () => {
    const pool = {
      query: vi.fn().mockResolvedValue({ rows: [] }),
      end: vi.fn(),
    };
    await expect(
      new DatabaseProbe(pool as unknown as PgPool).isReachable(),
    ).resolves.toBe(true);
    expect(pool.query).toHaveBeenCalledWith('SELECT 1');
  });

  it('is unreachable instead of throwing when the query fails', async () => {
    const pool = {
      query: vi.fn().mockRejectedValue(new Error('ECONNREFUSED')),
      end: vi.fn(),
    };
    await expect(
      new DatabaseProbe(pool as unknown as PgPool).isReachable(),
    ).resolves.toBe(false);
  });
});
