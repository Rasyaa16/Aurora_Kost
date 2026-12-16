import { FastifyInstance } from 'fastify';
import { getPool } from '../../db/pool.js';
import { requireAuth } from '../../middleware/auth.js';
import { AppError, sendSuccess } from '../../utils/response.js';

export async function notificationsRoutes(app: FastifyInstance): Promise<void> {
  // GET /notifications
  app.get('/notifications', { preHandler: [requireAuth] }, async (request, reply) => {
    const q = request.query as { limit?: string; offset?: string };
    const limit = Math.min(Math.max(Number(q.limit ?? 30), 1), 100);
    const offset = Math.max(Number(q.offset ?? 0), 0);
    const db = getPool();

    const res = await db.query(
      `SELECT id, type, channel, title, body, reference_type, reference_id, read_at, delivered_at, created_at
       FROM notifications
       WHERE user_id = $1
       ORDER BY created_at DESC
       LIMIT $2 OFFSET $3`,
      [request.authUser!.id, limit, offset]
    );

    return sendSuccess(
      reply,
      request,
      res.rows.map((n) => ({
        ...n,
        id: Number(n.id),
        reference_id: n.reference_id ? Number(n.reference_id) : null,
        is_read: n.read_at !== null,
      }))
    );
  });

  // GET /notifications/unread-count
  app.get('/notifications/unread-count', { preHandler: [requireAuth] }, async (request, reply) => {
    const db = getPool();
    const res = await db.query<{ cnt: string }>(
      'SELECT COUNT(*) AS cnt FROM notifications WHERE user_id = $1 AND read_at IS NULL',
      [request.authUser!.id]
    );
    return sendSuccess(reply, request, { unread_count: Number(res.rows[0]?.cnt ?? 0) });
  });

  // POST /notifications/:id/read
  app.post('/notifications/:id/read', { preHandler: [requireAuth] }, async (request, reply) => {
    const { id } = request.params as { id: string };
    const db = getPool();
    const res = await db.query(
      `UPDATE notifications SET read_at = COALESCE(read_at, NOW())
       WHERE id = $1 AND user_id = $2 RETURNING id, read_at`,
      [Number(id), request.authUser!.id]
    );
    if (res.rows.length === 0) {
      throw new AppError(404, 'NOTIFICATION_NOT_FOUND', 'Notifikasi tidak ditemukan.');
    }
    return sendSuccess(reply, request, {
      id: Number(res.rows[0].id),
      read_at: res.rows[0].read_at,
    });
  });

  // POST /notifications/read-all
  app.post('/notifications/read-all', { preHandler: [requireAuth] }, async (request, reply) => {
    const db = getPool();
    await db.query(
      'UPDATE notifications SET read_at = NOW() WHERE user_id = $1 AND read_at IS NULL',
      [request.authUser!.id]
    );
    return sendSuccess(reply, request, { all_read: true });
  });
}
