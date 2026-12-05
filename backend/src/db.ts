import { Pool } from 'pg';
import {
  APP_DB_USER,
  AUTH_DB_USER,
  type AppConfig
} from './config.js';

export interface DatabasePools {
  readonly app: Pool;
  readonly auth: Pool;
}

export interface ReadinessPool {
  query(text: string): Promise<{ rowCount: number | null }>;
}

export function createPools(config: AppConfig): DatabasePools {
  const shared = {
    host: config.database.host,
    port: config.database.port,
    database: config.database.name,
    max: 5,
    idleTimeoutMillis: 10_000,
    connectionTimeoutMillis: 5_000,
    application_name: 'axiora-local-backend'
  };

  return {
    app: new Pool({ ...shared, user: APP_DB_USER, password: config.database.appPassword }),
    auth: new Pool({ ...shared, user: AUTH_DB_USER, password: config.database.authPassword })
  };
}

export async function checkPool(pool: ReadinessPool): Promise<void> {
  const result = await pool.query('SELECT 1');
  if (result.rowCount !== 1) {
    throw new Error('Database readiness query returned an unexpected result');
  }
}

export async function closePools(pools: DatabasePools): Promise<void> {
  await Promise.all([pools.app.end(), pools.auth.end()]);
}
