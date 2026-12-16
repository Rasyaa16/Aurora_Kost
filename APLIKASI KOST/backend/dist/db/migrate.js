import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { getPool } from './pool.js';
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
export async function runMigrations(db = getPool()) {
    const migrationsDir = path.join(__dirname, 'migrations');
    const files = (await fs.readdir(migrationsDir))
        .filter((f) => f.endsWith('.sql'))
        .sort();
    await db.query(`
    CREATE TABLE IF NOT EXISTS schema_migrations (
      version VARCHAR(64) PRIMARY KEY,
      applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    );
  `);
    for (const file of files) {
        const existing = await db.query('SELECT version FROM schema_migrations WHERE version = $1', [file]);
        if (existing.rows.length > 0) {
            continue;
        }
        const sql = await fs.readFile(path.join(migrationsDir, file), 'utf8');
        const client = await db.connect();
        try {
            await client.query('BEGIN');
            await client.query(sql);
            await client.query('INSERT INTO schema_migrations (version) VALUES ($1)', [file]);
            await client.query('COMMIT');
            console.log(`[migrate] Applied ${file}`);
        }
        catch (err) {
            await client.query('ROLLBACK');
            throw err;
        }
        finally {
            client.release();
        }
    }
}
if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(__filename)) {
    runMigrations()
        .then(async () => {
        console.log('[migrate] All migrations complete.');
        await getPool().end();
        process.exit(0);
    })
        .catch(async (err) => {
        console.error('[migrate] Migration failed:', err);
        await getPool().end();
        process.exit(1);
    });
}
//# sourceMappingURL=migrate.js.map