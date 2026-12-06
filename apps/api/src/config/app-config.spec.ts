import { loadConfig } from './app-config.js';

describe('loadConfig', () => {
  const databaseUrl = 'postgres://user:pass@localhost:5432/db';

  it('defaults the port to 8080 so every backend implementation listens on the same port', () => {
    expect(loadConfig({ DATABASE_URL: databaseUrl })).toEqual({
      port: 8080,
      databaseUrl,
    });
  });

  it('reads an explicit port', () => {
    expect(loadConfig({ DATABASE_URL: databaseUrl, PORT: '3001' }).port).toBe(
      3001,
    );
  });

  it('fails fast when DATABASE_URL is missing', () => {
    expect(() => loadConfig({})).toThrow(/DATABASE_URL is required/);
  });

  it.each(['abc', '0', '70000', '80.5'])(
    'rejects an invalid port "%s"',
    (port) => {
      expect(() =>
        loadConfig({ DATABASE_URL: databaseUrl, PORT: port }),
      ).toThrow(/PORT must be/);
    },
  );
});
