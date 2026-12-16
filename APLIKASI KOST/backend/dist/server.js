import { env } from './config/env.js';
import { buildApp } from './app.js';
import { runMigrations } from './db/migrate.js';
import { getPool } from './db/pool.js';
import { seedDatabase } from './db/seed.js';
import { startScheduler, stopScheduler } from './jobs/scheduler.js';
async function main() {
    await runMigrations();
    await seedDatabase();
    const app = await buildApp();
    if (env.enableScheduler) {
        startScheduler();
    }
    const shutdown = async () => {
        stopScheduler();
        await app.close();
        await getPool().end();
        process.exit(0);
    };
    process.on('SIGINT', shutdown);
    process.on('SIGTERM', shutdown);
    await app.listen({ port: env.port, host: '0.0.0.0' });
    console.log(`[aurora-kost-api] Listening on http://0.0.0.0:${env.port}/api/v1`);
}
main().catch((err) => {
    console.error('[aurora-kost-api] Fatal startup error:', err);
    process.exit(1);
});
//# sourceMappingURL=server.js.map