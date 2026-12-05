import 'dotenv/config';

export const EXPECTED_DB_HOST = '127.0.0.1';
export const EXPECTED_DB_PORT = 5432;
export const EXPECTED_DB_NAME = 'DBAXIORA';
export const EXPECTED_APP_HOST = '127.0.0.1';
export const APP_DB_USER = 'axiora_app';
export const AUTH_DB_USER = 'axiora_auth';

export interface AppConfig {
  readonly nodeEnv: string;
  readonly host: string;
  readonly port: number;
  readonly database: {
    readonly host: string;
    readonly port: number;
    readonly name: string;
    readonly appPassword: string;
    readonly authPassword: string;
  };
}

function required(name: string, value: string | undefined): string {
  if (!value) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return value;
}

function numberValue(name: string, value: string | undefined, fallback?: number): number {
  const raw = value ?? (fallback === undefined ? undefined : String(fallback));
  const parsed = Number(raw);
  if (!Number.isInteger(parsed) || parsed <= 0) {
    throw new Error(`Invalid numeric environment variable: ${name}`);
  }
  return parsed;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const host = env.DB_HOST ?? EXPECTED_DB_HOST;
  const port = numberValue('DB_PORT', env.DB_PORT, EXPECTED_DB_PORT);
  const name = env.DB_NAME ?? EXPECTED_DB_NAME;

  if (host !== EXPECTED_DB_HOST || port !== EXPECTED_DB_PORT || name !== EXPECTED_DB_NAME) {
    throw new Error('Unsafe database target: only local DBAXIORA is permitted');
  }

  const appHost = env.HOST ?? EXPECTED_APP_HOST;
  if (appHost !== EXPECTED_APP_HOST) {
    throw new Error('Unsafe server bind address: only local access is permitted');
  }

  return {
    nodeEnv: env.NODE_ENV ?? 'development',
    host: appHost,
    port: numberValue('PORT', env.PORT, 3000),
    database: {
      host,
      port,
      name,
      appPassword: required('DB_APP_PASSWORD', env.DB_APP_PASSWORD),
      authPassword: required('DB_AUTH_PASSWORD', env.DB_AUTH_PASSWORD)
    }
  };
}
