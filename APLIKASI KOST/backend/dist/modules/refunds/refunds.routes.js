import { z } from 'zod';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireActiveAccount, requireUser } from '../../middleware/auth.js';
import { notifyAllAdmins } from '../../services/notifications.js';
import { AppError, sendSuccess } from '../../utils/response.js';
export async function refundsRoutes(app) {
    // GET /refunds
    app.get('/refunds', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const db = getPool();
        const isAdmin = request.authUser.role === 'ADMIN';
        const where = isAdmin ? '' : 'WHERE r.requested_by = $1';
        const params = isAdmin ? [] : [request.authUser.id];
        const res = await db.query(`SELECT r.*, b.booking_code, b.room_code_snapshot, u.name AS user_name,
              p.payment_type, p.amount AS original_payment_amount
       FROM refunds r
       JOIN bookings b ON b.id = r.booking_id
       JOIN users u ON u.id = r.requested_by
       JOIN payments p ON p.id = r.payment_id
       ${where}
       ORDER BY r.created_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((rf) => ({
            id: Number(rf.id),
            payment_id: Number(rf.payment_id),
            booking_id: Number(rf.booking_id),
            booking_code: rf.booking_code,
            room_code: rf.room_code_snapshot,
            user_name: rf.user_name,
            payment_type: rf.payment_type,
            original_payment_amount: Number(rf.original_payment_amount),
            amount: Number(rf.amount),
            reason: rf.reason,
            recipient_bank: rf.recipient_bank,
            recipient_account_number: rf.recipient_account_number,
            recipient_account_holder: rf.recipient_account_holder,
            status: rf.status,
            transfer_reference: rf.transfer_reference,
            processed_at: rf.processed_at,
            failure_reason: rf.failure_reason,
            rejection_reason: rf.rejection_reason,
            created_at: rf.created_at,
        })));
    });
    // POST /refunds (User submits refund request / updates bank account details for eligible payment)
    app.post('/refunds', { preHandler: [requireUser] }, async (request, reply) => {
        const schema = z.object({
            payment_id: z.number().int().positive(),
            amount: z.number().positive().optional(),
            reason: z.string().trim().min(5).max(500),
            recipient_bank: z.string().trim().min(2).max(100),
            recipient_account_number: z.string().trim().min(5).max(60),
            recipient_account_holder: z.string().trim().min(2).max(150),
        });
        const body = schema.parse(request.body);
        const userId = request.authUser.id;
        const refund = await withTransaction(async (client) => {
            const payRes = await client.query(`SELECT p.*, b.status AS booking_status, b.booking_code
         FROM payments p
         JOIN bookings b ON b.id = p.booking_id
         WHERE p.id = $1 FOR UPDATE OF p`, [body.payment_id]);
            if (payRes.rows.length === 0) {
                throw new AppError(404, 'PAYMENT_NOT_FOUND', 'Pembayaran tidak ditemukan.');
            }
            const p = payRes.rows[0];
            if (Number(p.user_id) !== userId) {
                throw new AppError(403, 'FORBIDDEN', 'Anda tidak berhak mengajukan refund untuk transaksi ini.');
            }
            if (p.status !== 'VERIFIED') {
                throw new AppError(409, 'PAYMENT_NOT_VERIFIED', 'Hanya pembayaran yang sudah VERIFIED yang dapat diajukan refund.');
            }
            // Check remaining refundable balance (PRD 19.7: total refund <= verified payment - prior refunds)
            const priorRes = await client.query(`SELECT COALESCE(SUM(amount), 0) AS total_refunded
         FROM refunds
         WHERE payment_id = $1 AND status NOT IN ('REJECTED')`, [body.payment_id]);
            const alreadyRefunded = Number(priorRes.rows[0]?.total_refunded ?? 0);
            const maxRefundable = Number(p.amount) - alreadyRefunded;
            const requestedAmount = body.amount ?? maxRefundable;
            if (maxRefundable <= 0 || requestedAmount > maxRefundable) {
                throw new AppError(422, 'REFUND_LIMIT_EXCEEDED', `Nominal refund melebihi sisa dana yang dapat dikembalikan (maksimal Rp${maxRefundable.toLocaleString('id-ID')}).`);
            }
            const ins = await client.query(`INSERT INTO refunds (
          payment_id, booking_id, requested_by, amount, reason,
          recipient_bank, recipient_account_number, recipient_account_holder, status
        ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'REQUESTED') RETURNING *`, [
                p.id,
                p.booking_id,
                userId,
                requestedAmount,
                body.reason,
                body.recipient_bank,
                body.recipient_account_number,
                body.recipient_account_holder,
            ]);
            await notifyAllAdmins({
                type: 'ADMIN_REFUND_REQUESTED',
                title: `Permohonan Refund Baru (${p.booking_code})`,
                body: `${request.authUser.name} mengajukan refund Rp${requestedAmount.toLocaleString('id-ID')}.`,
                referenceType: 'REFUND',
                referenceId: Number(ins.rows[0].id),
                idempotencyKey: `admin-refund-req:${ins.rows[0].id}`,
            }, client);
            return ins.rows[0];
        });
        return sendSuccess(reply, request, {
            ...refund,
            id: Number(refund.id),
            payment_id: Number(refund.payment_id),
            booking_id: Number(refund.booking_id),
            amount: Number(refund.amount),
        }, 201);
    });
    // GET /refunds/:id
    app.get('/refunds/:id', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const res = await db.query(`SELECT r.*, b.booking_code, b.room_code_snapshot, u.name AS user_name
       FROM refunds r
       JOIN bookings b ON b.id = r.booking_id
       JOIN users u ON u.id = r.requested_by
       WHERE r.id = $1`, [Number(id)]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'REFUND_NOT_FOUND', 'Data refund tidak ditemukan.');
        }
        const rf = res.rows[0];
        if (request.authUser.role !== 'ADMIN' && Number(rf.requested_by) !== request.authUser.id) {
            throw new AppError(403, 'FORBIDDEN', 'Akses ditolak.');
        }
        return sendSuccess(reply, request, {
            ...rf,
            id: Number(rf.id),
            payment_id: Number(rf.payment_id),
            booking_id: Number(rf.booking_id),
            amount: Number(rf.amount),
        });
    });
    // PATCH /refunds/:id/recipient (User updates bank details when refund record auto-created on expiry or FAILED)
    app.patch('/refunds/:id/recipient', { preHandler: [requireUser] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            recipient_bank: z.string().trim().min(2).max(100),
            recipient_account_number: z.string().trim().min(5).max(60),
            recipient_account_holder: z.string().trim().min(2).max(150),
        })
            .parse(request.body);
        const db = getPool();
        const res = await db.query(`UPDATE refunds
       SET recipient_bank = $1, recipient_account_number = $2, recipient_account_holder = $3, updated_at = NOW()
       WHERE id = $4 AND requested_by = $5 AND status IN ('REQUESTED', 'APPROVED', 'FAILED')
       RETURNING *`, [
            body.recipient_bank,
            body.recipient_account_number,
            body.recipient_account_holder,
            Number(id),
            request.authUser.id,
        ]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'REFUND_NOT_UPDATABLE', 'Refund tidak ditemukan atau sudah selesai diproses.');
        }
        return sendSuccess(reply, request, {
            ...res.rows[0],
            id: Number(res.rows[0].id),
            amount: Number(res.rows[0].amount),
        });
    });
}
//# sourceMappingURL=refunds.routes.js.map