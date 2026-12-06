import {
  Global,
  Inject,
  Logger,
  Module,
  OnApplicationShutdown,
} from '@nestjs/common';
import pg from 'pg';
import { APP_CONFIG, type AppConfig } from '../config/app-config.js';

export const PG_POOL = Symbol('PG_POOL');

/** The subset of pg.Pool the app depends on, so tests can substitute a fake. */
export type PgPool = Pick<pg.Pool, 'query' | 'end'>;

const logger = new Logger('Database');

export function createPgPool(databaseUrl: string): pg.Pool {
  const pool = new pg.Pool({
    connectionString: databaseUrl,
    max: 10,
    // Bounded timeouts keep readiness probes from hanging when the database is unreachable.
    connectionTimeoutMillis: 2_000,
    query_timeout: 5_000,
  });
  // When the server drops an idle connection (restart, failover), pg emits 'error' on the pool.
  // Without a listener Node treats it as unhandled and kills the whole process; the pool
  // already discards the broken client, so logging is all that is needed here.
  pool.on('error', (error) => {
    logger.warn(`Idle database connection lost: ${error.message}`);
  });
  return pool;
}

@Global()
@Module({
  providers: [
    {
      provide: PG_POOL,
      inject: [APP_CONFIG],
      useFactory: (config: AppConfig): PgPool =>
        createPgPool(config.databaseUrl),
    },
  ],
  exports: [PG_POOL],
})
export class DatabaseModule implements OnApplicationShutdown {
  constructor(@Inject(PG_POOL) private readonly pool: PgPool) {}

  async onApplicationShutdown(): Promise<void> {
    await this.pool.end();
  }
}
