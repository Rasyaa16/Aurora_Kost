import path from 'node:path';

export interface EnvConfig {
  nodeEnv: string;
  port: number;
  databaseUrl: string;
  jwtAccessSecret: string;
  jwtRefreshSecret: string;
  accessTokenTtlMinutes: number;
  refreshTokenTtlDays: number;
  storageDir: string;
  appBaseUrl: string;
  corsOrigin: string;
  enableScheduler: boolean;
}

export function loadEnv(): EnvConfig {
  return {
    nodeEnv: process.env.NODE_ENV ?? 'development',
    port: Number(process.env.PORT ?? 3000),
    databaseUrl:
      process.env.DATABASE_URL ??
      'postgresql://aurora_admin:aurora_secret_password@localhost:5432/aurora_kost',
    jwtAccessSecret:
      process.env.JWT_ACCESS_SECRET ??
      'dev-aurora-kost-access-secret-min-32-characters-long',
    jwtRefreshSecret:
      process.env.JWT_REFRESH_SECRET ??
      'dev-aurora-kost-refresh-secret-min-32-characters-long',
    accessTokenTtlMinutes: Number(process.env.ACCESS_TOKEN_TTL_MINUTES ?? 15),
    refreshTokenTtlDays: Number(process.env.REFRESH_TOKEN_TTL_DAYS ?? 30),
    storageDir: path.resolve(process.env.STORAGE_DIR ?? path.join(process.cwd(), 'storage')),
    appBaseUrl: process.env.APP_BASE_URL ?? 'http://localhost:3000',
    corsOrigin: process.env.CORS_ORIGIN ?? '*',
    enableScheduler: (process.env.ENABLE_SCHEDULER ?? 'true') === 'true',
  };
}

export const env = loadEnv();
