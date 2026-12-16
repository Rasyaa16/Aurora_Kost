import { getPool } from '../../db/pool.js';
import { requireActiveAccount } from '../../middleware/auth.js';
import { sendSuccess } from '../../utils/response.js';
import { computeInvoiceDerivedStatus } from '../bookings/bookings.routes.js';
export async function invoicesRoutes(app) {
    // GET /invoices (User sees own invoices; Admin sees all)
    app.get('/invoices', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const db = getPool();
        const isAdmin = request.authUser.role === 'ADMIN';
        const q = request.query;
        const conditions = [];
        const params = [];
        let idx = 1;
        if (!isAdmin) {
            conditions.push(`b.user_id = $${idx}`);
            params.push(request.authUser.id);
            idx++;
        }
        if (q.booking_id && !Number.isNaN(Number(q.booking_id))) {
            conditions.push(`ri.booking_id = $${idx}`);
            params.push(Number(q.booking_id));
            idx++;
        }
        const whereSql = conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';
        const res = await db.query(`SELECT ri.*, b.booking_code, b.room_code_snapshot, b.room_title_snapshot, b.user_id,
              u.name AS user_name,
              EXISTS(SELECT 1 FROM payments p WHERE p.invoice_id = ri.id AND p.status = 'PENDING') AS has_pending_payment,
              (SELECT p.rejection_reason FROM payments p WHERE p.invoice_id = ri.id AND p.status = 'REJECTED' ORDER BY p.rejected_at DESC LIMIT 1) AS last_rejection_reason
       FROM rent_invoices ri
       JOIN bookings b ON b.id = ri.booking_id
       JOIN users u ON u.id = b.user_id
       ${whereSql}
       ORDER BY ri.due_date ASC, ri.billing_month ASC`, params);
        // Determine oldest unpaid invoice per booking so UI can highlight which invoice is payable
        const oldestUnpaidByBooking = {};
        for (const row of res.rows) {
            if (row.status === 'UNPAID') {
                const bid = Number(row.booking_id);
                if (!oldestUnpaidByBooking[bid]) {
                    oldestUnpaidByBooking[bid] = Number(row.id);
                }
            }
        }
        let items = res.rows.map((inv) => {
            const derived = computeInvoiceDerivedStatus(inv);
            const bid = Number(inv.booking_id);
            return {
                id: Number(inv.id),
                booking_id: bid,
                booking_code: inv.booking_code,
                room_code: inv.room_code_snapshot,
                room_title: inv.room_title_snapshot,
                user_id: Number(inv.user_id),
                user_name: inv.user_name,
                invoice_number: inv.invoice_number,
                billing_period_start: inv.billing_period_start instanceof Date
                    ? inv.billing_period_start.toISOString().slice(0, 10)
                    : String(inv.billing_period_start).slice(0, 10),
                billing_period_end: inv.billing_period_end instanceof Date
                    ? inv.billing_period_end.toISOString().slice(0, 10)
                    : String(inv.billing_period_end).slice(0, 10),
                billing_month: Number(inv.billing_month),
                due_date: inv.due_date instanceof Date
                    ? inv.due_date.toISOString().slice(0, 10)
                    : String(inv.due_date).slice(0, 10),
                amount: Number(inv.amount),
                status: inv.status,
                derived_status: derived,
                has_pending_payment: Boolean(inv.has_pending_payment),
                last_rejection_reason: inv.last_rejection_reason,
                is_oldest_unpaid: oldestUnpaidByBooking[bid] === Number(inv.id),
                paid_at: inv.paid_at,
            };
        });
        if (q.status) {
            items = items.filter((item) => item.status === q.status || item.derived_status === q.status);
        }
        return sendSuccess(reply, request, items);
    });
}
//# sourceMappingURL=invoices.routes.js.map