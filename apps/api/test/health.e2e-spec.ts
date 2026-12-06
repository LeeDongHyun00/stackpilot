import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { APP_CONFIG } from '../src/config/app-config.js';
import { PG_POOL } from '../src/database/database.module.js';

// Boots the real module graph over HTTP; only the connection pool is faked so the suite
// runs without a database. Schema-level checks run against real Postgres in CI.
describe('Health endpoints (e2e)', () => {
  let app: INestApplication<App>;
  const pool = { query: vi.fn(), end: vi.fn().mockResolvedValue(undefined) };

  beforeEach(async () => {
    pool.query.mockReset();
    const moduleRef = await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(APP_CONFIG)
      .useValue({ port: 0, databaseUrl: 'postgres://unused' })
      .overrideProvider(PG_POOL)
      .useValue(pool)
      .compile();

    app = moduleRef.createNestApplication();
    await app.init();
  });

  afterEach(async () => {
    await app.close();
  });

  it('GET /healthz returns 200', () => {
    return request(app.getHttpServer())
      .get('/healthz')
      .expect(200, { status: 'ok' });
  });

  it('GET /readyz returns 200 when the database answers', () => {
    pool.query.mockResolvedValue({ rows: [{ '?column?': 1 }] });
    return request(app.getHttpServer())
      .get('/readyz')
      .expect(200, { status: 'ok', checks: { database: 'up' } });
  });

  it('GET /readyz returns 503 when the database is down', () => {
    pool.query.mockRejectedValue(new Error('connection refused'));
    return request(app.getHttpServer())
      .get('/readyz')
      .expect(503, { status: 'unavailable', checks: { database: 'down' } });
  });
});
