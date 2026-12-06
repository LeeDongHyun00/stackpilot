import { createPgPool } from './database.module.js';

describe('createPgPool', () => {
  it('survives an idle-connection error instead of crashing the process', async () => {
    // Regression: a database restart terminated idle connections (SQLSTATE 57P01) and the
    // unhandled 'error' event on the pool took the whole API down.
    const pool = createPgPool('postgres://user:pass@127.0.0.1:1/unused');
    const serverShutdown = Object.assign(
      new Error('terminating connection due to administrator command'),
      {
        code: '57P01',
      },
    );

    expect(() => pool.emit('error', serverShutdown)).not.toThrow();
    await pool.end();
  });
});
