import { getPool } from '../db/pool.js';
export async function createNotification(input, client) {
    const db = client ?? getPool();
    await db.query(`INSERT INTO notifications
      (user_id, type, channel, title, body, reference_type, reference_id, idempotency_key)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
     ON CONFLICT (user_id, idempotency_key) WHERE idempotency_key IS NOT NULL DO NOTHING`, [
        input.userId,
        input.type,
        input.channel ?? 'IN_APP',
        input.title,
        input.body,
        input.referenceType ?? null,
        input.referenceId ?? null,
        input.idempotencyKey ?? null,
    ]);
}
export async function notifyAllAdmins(input, client) {
    const db = client ?? getPool();
    const admins = await db.query(`SELECT id FROM users WHERE role = 'ADMIN' AND account_status = 'ACTIVE'`);
    for (const admin of admins.rows) {
        await createNotification({
            ...input,
            userId: admin.id,
            idempotencyKey: input.idempotencyKey
                ? `${input.idempotencyKey}:admin:${admin.id}`
                : null,
        }, db);
    }
}
//# sourceMappingURL=notifications.js.map