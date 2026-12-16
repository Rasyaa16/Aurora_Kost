import { Pool } from 'pg';
import { env } from '../config/env.js';
let activePool = null;
export function getPool() {
    if (!activePool) {
        activePool = new Pool({
            connectionString: env.databaseUrl,
            max: 20,
            idleTimeoutMillis: 30000,
        });
    }
    return activePool;
}
export function setPool(customPool) {
    activePool = customPool;
}
export async function withTransaction(fn) {
    const pool = getPool();
    const client = await pool.connect();
    try {
        await client.query('BEGIN');
        const result = await fn(client);
        await client.query('COMMIT');
        return result;
    }
    catch (err) {
        await client.query('ROLLBACK');
        throw err;
    }
    finally {
        client.release();
    }
}
//# sourceMappingURL=pool.js.map