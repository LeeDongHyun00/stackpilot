export interface AppConfig {
  port: number;
  databaseUrl: string;
}

export const APP_CONFIG = Symbol('APP_CONFIG');

// Fail fast at boot: a container with missing configuration must crash loudly
// instead of starting and later reporting confusing runtime errors.
export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const databaseUrl = env.DATABASE_URL;
  if (!databaseUrl) {
    throw new Error('DATABASE_URL is required (see apps/api/.env.example)');
  }

  // 8080 is the port shared by every backend implementation (see docs/adr/0001).
  const rawPort = env.PORT ?? '8080';
  const port = Number(rawPort);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(
      `PORT must be an integer between 1 and 65535, got "${rawPort}"`,
    );
  }

  return { port, databaseUrl };
}
