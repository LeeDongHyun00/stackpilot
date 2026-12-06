import { Inject, Injectable, Logger } from '@nestjs/common';
import { PG_POOL, type PgPool } from '../database/database.module.js';

@Injectable()
export class DatabaseProbe {
  private readonly logger = new Logger(DatabaseProbe.name);

  constructor(@Inject(PG_POOL) private readonly pool: PgPool) {}

  async isReachable(): Promise<boolean> {
    try {
      await this.pool.query('SELECT 1');
      return true;
    } catch (error) {
      // Logged here because the readiness response intentionally hides error details from callers.
      this.logger.warn(
        `Database readiness check failed: ${(error as Error).message}`,
      );
      return false;
    }
  }
}
