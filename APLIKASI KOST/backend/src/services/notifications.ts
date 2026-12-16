import { PoolClientLike, getPool } from '../db/pool.js';

export interface NotificationInput {
  userId: number;
  type: string;
  title: string;
  body: string;
  referenceType?: string | null;
  referenceId?: number | null;
  idempotencyKey?: string | null;
  channel?: 'IN_APP' | 'EMAIL' | 'PUSH';
}

export async function createNotification(
  input: NotificationInput,
  client?: PoolClientLike
): Promise<void> {
  const db = client ?? getPool();
  await db.query(
    `INSERT INTO notifications
      (user_id, type, channel, title, body, reference_type, reference_id, idempotency_key)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
     ON CONFLICT (user_id, idempotency_key) WHERE idempotency_key IS NOT NULL DO NOTHING`,
    [
      input.userId,
      input.type,
      input.channel ?? 'IN_APP',
      input.title,
      input.body,
      input.referenceType ?? null,
      input.referenceId ?? null,
      input.idempotencyKey ?? null,
    ]
  );
}

export async function notifyAllAdmins(
  input: Omit<NotificationInput, 'userId'>,
  client?: PoolClientLike
): Promise<void> {
  const db = client ?? getPool();
  const admins = await db.query<{ id: number }>(
    `SELECT id FROM users WHERE role = 'ADMIN' AND account_status = 'ACTIVE'`
  );
  for (const admin of admins.rows) {
    await createNotification(
      {
        ...input,
        userId: admin.id,
        idempotencyKey: input.idempotencyKey
          ? `${input.idempotencyKey}:admin:${admin.id}`
          : null,
      },
      db as PoolClientLike
    );
  }
}
