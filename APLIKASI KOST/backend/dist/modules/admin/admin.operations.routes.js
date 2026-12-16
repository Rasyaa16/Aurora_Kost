import { z } from 'zod';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireAdmin } from '../../middleware/auth.js';
import { recordAdminAudit } from '../../services/audit.js';
import { createNotification } from '../../services/notifications.js';
import { computeMonthlyInvoiceDates } from '../../utils/date.js';
import { saveUploadedImage } from '../../utils/fileSecurity.js';
import { AppError, sendSuccess } from '../../utils/response.js';
import { computeInvoiceDerivedStatus, formatBooking } from '../bookings/bookings.routes.js';
export async function adminOperationsRoutes(app) {
    // GET /admin/dashboard (Section 7.1 minimum metrics)
    app.get('/admin/dashboard', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const roomsRes = await db.query(`SELECT COUNT(*) AS total,
              COUNT(*) FILTER (WHERE status = 'AVAILABLE') AS available,
              COUNT(*) FILTER (WHERE status = 'RESERVED') AS reserved,
              COUNT(*) FILTER (WHERE status = 'OCCUPIED') AS occupied,
              COUNT(*) FILTER (WHERE status = 'MAINTENANCE') AS maintenance
       FROM rooms WHERE archived_at IS NULL`);
        const rm = roomsRes.rows[0];
        const totalRooms = Number(rm.total);
        const occupiedRooms = Number(rm.occupied);
        const occupancyRate = totalRooms > 0 ? Math.round((occupiedRooms / totalRooms) * 1000) / 10 : 0;
        const bookingsRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status = 'WAITING_BOOKING_FEE') AS waiting_bf,
              COUNT(*) FILTER (WHERE status = 'WAITING_FIRST_MONTH_RENT') AS waiting_fmr,
              COUNT(*) FILTER (WHERE status = 'READY_TO_CHECK_IN') AS ready_checkin,
              COUNT(*) FILTER (WHERE status = 'OCCUPIED') AS occupied,
              COUNT(*) FILTER (WHERE status = 'EXPIRED') AS expired,
              COUNT(*) FILTER (WHERE status = 'CANCELLED') AS cancelled,
              COUNT(*) FILTER (WHERE created_at >= CURRENT_DATE) AS today_new
       FROM bookings`);
        const bk = bookingsRes.rows[0];
        const payRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status = 'PENDING') AS pending_cnt,
              COALESCE(SUM(amount) FILTER (WHERE status = 'PENDING'), 0) AS pending_amt,
              COUNT(*) FILTER (WHERE status = 'VERIFIED') AS verified_cnt,
              COALESCE(SUM(amount) FILTER (WHERE status = 'VERIFIED'), 0) AS verified_amt,
              COUNT(*) FILTER (WHERE status = 'REJECTED') AS rejected_cnt,
              COALESCE(SUM(amount) FILTER (WHERE status = 'VERIFIED' AND payment_type = 'BOOKING_FEE'), 0) AS booking_fee_rev,
              COALESCE(SUM(amount) FILTER (WHERE status = 'VERIFIED' AND payment_type = 'FIRST_MONTH_RENT'), 0) AS first_month_rev,
              COALESCE(SUM(amount) FILTER (WHERE status = 'VERIFIED' AND payment_type = 'MONTHLY_RENT'), 0) AS monthly_rent_rev
       FROM payments`);
        const py = payRes.rows[0];
        const overdueRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status = 'UNPAID' AND due_date < CURRENT_DATE) AS overdue_cnt,
              COALESCE(SUM(amount) FILTER (WHERE status = 'UNPAID' AND due_date < CURRENT_DATE), 0) AS overdue_amt,
              COALESCE(SUM(amount) FILTER (WHERE status = 'UNPAID'), 0) AS unpaid_amt
       FROM rent_invoices`);
        const ov = overdueRes.rows[0];
        const refundRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status IN ('REQUESTED','APPROVED','PROCESSING')) AS pending_cnt,
              COALESCE(SUM(amount) FILTER (WHERE status = 'REFUNDED'), 0) AS refunded_amt
       FROM refunds`);
        const tenantRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status = 'OCCUPIED' AND planned_end_date <= CURRENT_DATE + INTERVAL '30 days') AS ending_soon,
              COUNT(*) FILTER (WHERE status = 'COMPLETED') AS completed_cnt
       FROM bookings`);
        const repRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status IN ('REPORTED','REVIEWED','PROCESSING')) AS open_cnt,
              COUNT(*) FILTER (WHERE status = 'REPORTED') AS reported_cnt,
              COUNT(*) FILTER (WHERE status = 'PROCESSING') AS processing_cnt
       FROM reports`);
        const recentAudits = await db.query(`SELECT a.id, a.action, a.resource_type, a.resource_id, a.reason, a.created_at, u.name AS actor_name
       FROM admin_audit_logs a
       JOIN users u ON u.id = a.actor_user_id
       ORDER BY a.created_at DESC LIMIT 8`);
        return sendSuccess(reply, request, {
            rooms: {
                total: totalRooms,
                available: Number(rm.available),
                reserved: Number(rm.reserved),
                occupied: occupiedRooms,
                maintenance: Number(rm.maintenance),
                occupancy_rate_percent: occupancyRate,
            },
            bookings: {
                today_new: Number(bk.today_new),
                active_total: Number(bk.waiting_bf) +
                    Number(bk.waiting_fmr) +
                    Number(bk.ready_checkin) +
                    Number(bk.occupied),
                waiting_booking_fee: Number(bk.waiting_bf),
                waiting_first_month_rent: Number(bk.waiting_fmr),
                ready_to_check_in: Number(bk.ready_checkin),
                occupied: Number(bk.occupied),
                expired: Number(bk.expired),
                cancelled: Number(bk.cancelled),
            },
            payments: {
                pending_count: Number(py.pending_cnt),
                pending_amount: Number(py.pending_amt),
                verified_count: Number(py.verified_cnt),
                verified_amount: Number(py.verified_amt),
                rejected_count: Number(py.rejected_cnt),
            },
            finance: {
                total_verified_revenue: Number(py.verified_amt),
                booking_fee_revenue: Number(py.booking_fee_rev),
                first_month_revenue: Number(py.first_month_rev),
                monthly_rent_revenue: Number(py.monthly_rent_rev),
                refunded_total: Number(refundRes.rows[0].refunded_amt),
                pending_refund_count: Number(refundRes.rows[0].pending_cnt),
                overdue_invoice_count: Number(ov.overdue_cnt),
                overdue_amount: Number(ov.overdue_amt),
                total_unpaid_amount: Number(ov.unpaid_amt),
            },
            tenants: {
                active_count: occupiedRooms,
                ending_within_30_days: Number(tenantRes.rows[0].ending_soon),
                checked_out_count: Number(tenantRes.rows[0].completed_cnt),
            },
            operations: {
                open_reports_count: Number(repRes.rows[0].open_cnt),
                reported_count: Number(repRes.rows[0].reported_cnt),
                processing_count: Number(repRes.rows[0].processing_cnt),
                recent_activities: recentAudits.rows,
            },
        });
    });
    // GET /admin/bookings
    app.get('/admin/bookings', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [];
        const params = [];
        let idx = 1;
        if (q.status) {
            conds.push(`b.status = $${idx}`);
            params.push(q.status);
            idx++;
        }
        if (q.room_id && !Number.isNaN(Number(q.room_id))) {
            conds.push(`b.room_id = $${idx}`);
            params.push(Number(q.room_id));
            idx++;
        }
        if (q.search && q.search.trim()) {
            conds.push(`(LOWER(b.booking_code) LIKE $${idx} OR LOWER(u.name) LIKE $${idx} OR LOWER(u.email) LIKE $${idx} OR LOWER(b.room_code_snapshot) LIKE $${idx})`);
            params.push(`%${q.search.trim().toLowerCase()}%`);
            idx++;
        }
        const whereSql = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        const res = await db.query(`SELECT b.*, u.name AS user_name, u.email AS user_email, u.phone AS user_phone
       FROM bookings b
       JOIN users u ON u.id = b.user_id
       ${whereSql}
       ORDER BY b.created_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((r) => ({
            ...formatBooking(r),
            user_name: r.user_name,
            user_email: r.user_email,
            user_phone: r.user_phone,
        })));
    });
    // POST /admin/bookings/:id/check-in (ACC-PAY-04, ACC-INV-01, TC-13, TC-29)
    app.post('/admin/bookings/:id/check-in', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const bookingId = Number(id);
        const body = z.object({ note: z.string().max(400).optional() }).parse(request.body ?? {});
        const result = await withTransaction(async (client) => {
            const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
                bookingId,
            ]);
            if (bRes.rows.length === 0) {
                throw new AppError(404, 'BOOKING_NOT_FOUND', 'Booking tidak ditemukan.');
            }
            const b = bRes.rows[0];
            if (b.status !== 'READY_TO_CHECK_IN') {
                throw new AppError(409, 'BOOKING_NOT_READY_FOR_CHECKIN', `Check-in hanya dapat dilakukan pada booking berstatus READY_TO_CHECK_IN (saat ini: ${b.status}).`);
            }
            // Verify first month rent is indeed VERIFIED
            const firstRentRes = await client.query(`SELECT id FROM payments WHERE booking_id = $1 AND payment_type = 'FIRST_MONTH_RENT' AND status = 'VERIFIED'`, [bookingId]);
            if (firstRentRes.rows.length === 0) {
                throw new AppError(409, 'FIRST_MONTH_RENT_UNVERIFIED', 'Sewa bulan pertama belum terverifikasi.');
            }
            await client.query(`UPDATE bookings
         SET status = 'OCCUPIED', actual_checkin_at = NOW(), reserved_until = NULL, updated_at = NOW()
         WHERE id = $1`, [bookingId]);
            await client.query(`UPDATE rooms SET status = 'OCCUPIED', updated_at = NOW() WHERE id = $1`, [
                b.room_id,
            ]);
            await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
         VALUES ($1, 'READY_TO_CHECK_IN', 'OCCUPIED', $2, $3)`, [bookingId, request.authUser.id, body.note ?? 'Penghuni check-in oleh Admin.']);
            // Generate monthly rent invoices for months 2..duration_months idempotently (ACC-INV-01)
            const checkinStr = b.checkin_date instanceof Date
                ? b.checkin_date.toISOString().slice(0, 10)
                : String(b.checkin_date).slice(0, 10);
            const generatedInvoices = [];
            for (let m = 2; m <= Number(b.duration_months); m++) {
                const { periodStart, periodEnd, dueDate } = computeMonthlyInvoiceDates(checkinStr, m, Number(b.payment_due_day_snapshot));
                const invNumber = `INV-${b.booking_code}-M${String(m).padStart(2, '0')}`;
                const insInv = await client.query(`INSERT INTO rent_invoices (
            booking_id, invoice_number, billing_period_start, billing_period_end,
            billing_month, due_date, amount, status
          ) VALUES ($1, $2, $3, $4, $5, $6, $7, 'UNPAID')
          ON CONFLICT (booking_id, billing_month) DO NOTHING
          RETURNING *`, [bookingId, invNumber, periodStart, periodEnd, m, dueDate, b.monthly_price_snapshot]);
                if (insInv.rows.length > 0)
                    generatedInvoices.push(insInv.rows[0]);
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'BOOKING_CHECK_IN',
                resourceType: 'BOOKING',
                resourceId: bookingId,
                oldValue: { status: 'READY_TO_CHECK_IN' },
                newValue: { status: 'OCCUPIED', invoices_generated: generatedInvoices.length },
                reason: body.note ?? null,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            await createNotification({
                userId: Number(b.user_id),
                type: 'CHECK_IN_COMPLETED',
                title: `Selamat Menghuni Kamar ${b.room_code_snapshot}!`,
                body: `Check-in booking ${b.booking_code} berhasil. ${generatedInvoices.length} tagihan bulanan lanjutan telah diterbitkan.`,
                referenceType: 'BOOKING',
                referenceId: bookingId,
                idempotencyKey: `checkin:${bookingId}`,
            }, client);
            return { booking_id: bookingId, status: 'OCCUPIED', invoices_generated: generatedInvoices.length };
        });
        return sendSuccess(reply, request, result);
    });
    // POST /admin/bookings/:id/checkout (TC-16: overdue/due invoices remain payable; future un-due invoices cancelled)
    app.post('/admin/bookings/:id/checkout', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const bookingId = Number(id);
        const body = z
            .object({
            note: z.string().max(400).optional(),
            cancel_future_invoices: z.boolean().optional().default(true),
        })
            .parse(request.body ?? {});
        const result = await withTransaction(async (client) => {
            const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
                bookingId,
            ]);
            if (bRes.rows.length === 0) {
                throw new AppError(404, 'BOOKING_NOT_FOUND', 'Booking tidak ditemukan.');
            }
            const b = bRes.rows[0];
            if (b.status !== 'OCCUPIED') {
                throw new AppError(409, 'BOOKING_NOT_OCCUPIED', 'Hanya booking OCCUPIED yang dapat checkout.');
            }
            await client.query(`UPDATE bookings SET status = 'COMPLETED', actual_checkout_at = NOW(), updated_at = NOW() WHERE id = $1`, [bookingId]);
            await client.query(`UPDATE rooms SET status = 'AVAILABLE', available_since = NOW(), updated_at = NOW() WHERE id = $1`, [b.room_id]);
            let cancelledFutureCount = 0;
            if (body.cancel_future_invoices) {
                const cancRes = await client.query(`UPDATE rent_invoices
           SET status = 'CANCELLED', updated_at = NOW()
           WHERE booking_id = $1 AND status = 'UNPAID' AND due_date > CURRENT_DATE
           RETURNING id`, [bookingId]);
                cancelledFutureCount = cancRes.rows.length;
            }
            await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
         VALUES ($1, 'OCCUPIED', 'COMPLETED', $2, $3)`, [bookingId, request.authUser.id, body.note ?? 'Checkout penghuni diproses Admin.']);
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'BOOKING_CHECKOUT',
                resourceType: 'BOOKING',
                resourceId: bookingId,
                oldValue: { status: 'OCCUPIED' },
                newValue: { status: 'COMPLETED', cancelled_future_invoices: cancelledFutureCount },
                reason: body.note ?? null,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            await createNotification({
                userId: Number(b.user_id),
                type: 'CHECKOUT_COMPLETED',
                title: `Checkout Kamar ${b.room_code_snapshot} Selesai`,
                body: 'Masa sewa Anda telah selesai. Terima kasih telah tinggal di Aurora Kost.',
                referenceType: 'BOOKING',
                referenceId: bookingId,
                idempotencyKey: `checkout:${bookingId}`,
            }, client);
            return { booking_id: bookingId, status: 'COMPLETED', cancelled_future_invoices: cancelledFutureCount };
        });
        return sendSuccess(reply, request, result);
    });
    // GET /admin/payments
    app.get('/admin/payments', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [];
        const params = [];
        let idx = 1;
        if (q.status) {
            conds.push(`p.status = $${idx}`);
            params.push(q.status);
            idx++;
        }
        if (q.payment_type) {
            conds.push(`p.payment_type = $${idx}`);
            params.push(q.payment_type);
            idx++;
        }
        const whereSql = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        const res = await db.query(`SELECT p.*, u.name AS user_name, u.email AS user_email, u.phone AS user_phone,
              b.booking_code, b.room_code_snapshot, ri.invoice_number
       FROM payments p
       JOIN users u ON u.id = p.user_id
       JOIN bookings b ON b.id = p.booking_id
       LEFT JOIN rent_invoices ri ON ri.id = p.invoice_id
       ${whereSql}
       ORDER BY CASE WHEN p.status = 'PENDING' THEN 0 ELSE 1 END, p.submitted_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((p) => ({
            ...p,
            id: Number(p.id),
            booking_id: Number(p.booking_id),
            invoice_id: p.invoice_id ? Number(p.invoice_id) : null,
            amount: Number(p.amount),
            proof_endpoint: `/api/v1/payments/${p.id}/proof`,
        })));
    });
    // POST /admin/payments/:id/verify (BR-PAY-08, TC-11, TC-12, TC-14)
    app.post('/admin/payments/:id/verify', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const paymentId = Number(id);
        const outcome = await withTransaction(async (client) => {
            const pRes = await client.query('SELECT * FROM payments WHERE id = $1 FOR UPDATE', [
                paymentId,
            ]);
            if (pRes.rows.length === 0) {
                throw new AppError(404, 'PAYMENT_NOT_FOUND', 'Pembayaran tidak ditemukan.');
            }
            const p = pRes.rows[0];
            if (p.status !== 'PENDING') {
                throw new AppError(409, 'PAYMENT_ALREADY_FINALIZED', `Pembayaran berstatus ${p.status} tidak dapat diverifikasi ulang.`);
            }
            await client.query(`UPDATE payments SET status = 'VERIFIED', verified_at = NOW(), verified_by = $1, updated_at = NOW() WHERE id = $2`, [request.authUser.id, paymentId]);
            const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
                p.booking_id,
            ]);
            const b = bRes.rows[0];
            if (p.payment_type === 'BOOKING_FEE' && b.status === 'WAITING_BOOKING_FEE') {
                await client.query(`UPDATE bookings
           SET status = 'WAITING_FIRST_MONTH_RENT',
               has_pending_payment = FALSE,
               reserved_until = NOW() + ($1 || ' days')::interval,
               updated_at = NOW()
           WHERE id = $2`, [String(b.first_rent_deadline_days_snapshot), b.id]);
                await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
           VALUES ($1, 'WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT', $2, 'Booking fee diverifikasi oleh Admin.')`, [b.id, request.authUser.id]);
                await createNotification({
                    userId: Number(b.user_id),
                    type: 'BOOKING_FEE_VERIFIED',
                    title: 'Booking Fee Terverifikasi',
                    body: `Booking fee ${b.booking_code} diterima. Silakan lunasi sewa bulan pertama dalam ${b.first_rent_deadline_days_snapshot} hari.`,
                    referenceType: 'BOOKING',
                    referenceId: Number(b.id),
                    idempotencyKey: `bf-verified:${paymentId}`,
                }, client);
            }
            else if (p.payment_type === 'FIRST_MONTH_RENT' && b.status === 'WAITING_FIRST_MONTH_RENT') {
                await client.query(`UPDATE bookings
           SET status = 'READY_TO_CHECK_IN',
               has_pending_payment = FALSE,
               reserved_until = NULL,
               updated_at = NOW()
           WHERE id = $1`, [b.id]);
                await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
           VALUES ($1, 'WAITING_FIRST_MONTH_RENT', 'READY_TO_CHECK_IN', $2, 'Sewa bulan pertama diverifikasi oleh Admin.')`, [b.id, request.authUser.id]);
                await createNotification({
                    userId: Number(b.user_id),
                    type: 'FIRST_RENT_VERIFIED',
                    title: 'Pembayaran Sewa Awal Terverifikasi',
                    body: `Booking ${b.booking_code} siap check-in! Silakan datang sesuai tanggal check-in Anda.`,
                    referenceType: 'BOOKING',
                    referenceId: Number(b.id),
                    idempotencyKey: `fr-verified:${paymentId}`,
                }, client);
            }
            else if (p.payment_type === 'MONTHLY_RENT' && p.invoice_id) {
                await client.query(`UPDATE rent_invoices SET status = 'PAID', paid_at = NOW(), updated_at = NOW() WHERE id = $1`, [p.invoice_id]);
                await createNotification({
                    userId: Number(b.user_id),
                    type: 'INVOICE_PAID',
                    title: 'Tagihan Bulanan Lunas',
                    body: `Pembayaran tagihan bulanan Rp${Number(p.amount).toLocaleString('id-ID')} telah diverifikasi.`,
                    referenceType: 'RENT_INVOICE',
                    referenceId: Number(p.invoice_id),
                    idempotencyKey: `inv-paid:${paymentId}`,
                }, client);
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'PAYMENT_VERIFIED',
                resourceType: 'PAYMENT',
                resourceId: paymentId,
                oldValue: { status: 'PENDING' },
                newValue: { status: 'VERIFIED', payment_type: p.payment_type, amount: Number(p.amount) },
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            return { id: paymentId, status: 'VERIFIED' };
        });
        return sendSuccess(reply, request, outcome);
    });
    // POST /admin/payments/:id/reject (BR-PAY-09, PRD 11.3: 24h rejection grace period, never shortens existing deadline)
    app.post('/admin/payments/:id/reject', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const { reason } = z.object({ reason: z.string().trim().min(3).max(500) }).parse(request.body);
        const paymentId = Number(id);
        const outcome = await withTransaction(async (client) => {
            const pRes = await client.query('SELECT * FROM payments WHERE id = $1 FOR UPDATE', [
                paymentId,
            ]);
            if (pRes.rows.length === 0) {
                throw new AppError(404, 'PAYMENT_NOT_FOUND', 'Pembayaran tidak ditemukan.');
            }
            const p = pRes.rows[0];
            if (p.status !== 'PENDING') {
                throw new AppError(409, 'PAYMENT_ALREADY_FINALIZED', `Pembayaran berstatus ${p.status} tidak dapat ditolak.`);
            }
            await client.query(`UPDATE payments SET status = 'REJECTED', rejected_at = NOW(), rejection_reason = $1, updated_at = NOW() WHERE id = $2`, [reason, paymentId]);
            if (p.payment_type === 'BOOKING_FEE' || p.payment_type === 'FIRST_MONTH_RENT') {
                const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
                    p.booking_id,
                ]);
                const b = bRes.rows[0];
                const graceHours = Number(b.rejection_grace_hours_snapshot ?? 24);
                // Never shorten existing deadline (PRD 11.3)
                await client.query(`UPDATE bookings
           SET has_pending_payment = FALSE,
               reserved_until = GREATEST(COALESCE(reserved_until, NOW()), NOW() + ($1 || ' hours')::interval),
               updated_at = NOW()
           WHERE id = $2`, [String(graceHours), b.id]);
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'PAYMENT_REJECTED',
                resourceType: 'PAYMENT',
                resourceId: paymentId,
                oldValue: { status: 'PENDING' },
                newValue: { status: 'REJECTED', reason },
                reason,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            await createNotification({
                userId: Number(p.user_id),
                type: 'PAYMENT_REJECTED',
                title: 'Bukti Pembayaran Ditolak',
                body: `Bukti pembayaran ditolak dengan alasan: "${reason}". Silakan unggah ulang bukti yang valid dalam masa tenggang 24 jam.`,
                referenceType: 'PAYMENT',
                referenceId: paymentId,
                idempotencyKey: `pay-rejected:${paymentId}`,
            }, client);
            return { id: paymentId, status: 'REJECTED', reason };
        });
        return sendSuccess(reply, request, outcome);
    });
    // Payment Accounts CRUD (ADM-011)
    app.get('/admin/payment-accounts', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM payment_accounts ORDER BY display_order ASC, id ASC');
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    app.post('/admin/payment-accounts', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            bank_name: z.string().trim().min(2).max(100),
            account_number: z.string().trim().min(4).max(60),
            account_holder: z.string().trim().min(2).max(150),
            branch: z.string().max(120).optional().nullable(),
            display_order: z.number().int().optional().default(0),
        })
            .parse(request.body);
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const ins = await db.query(`INSERT INTO payment_accounts (property_id, bank_name, account_number, account_holder, branch, display_order)
       VALUES ($1, $2, $3, $4, $5, $6) RETURNING *`, [propRes.rows[0].id, body.bank_name, body.account_number, body.account_holder, body.branch ?? null, body.display_order]);
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'PAYMENT_ACCOUNT_CREATED',
            resourceType: 'PAYMENT_ACCOUNT',
            resourceId: Number(ins.rows[0].id),
            newValue: body,
            requestId: request.id,
        });
        return sendSuccess(reply, request, { ...ins.rows[0], id: Number(ins.rows[0].id) }, 201);
    });
    app.patch('/admin/payment-accounts/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            bank_name: z.string().trim().min(2).max(100).optional(),
            account_number: z.string().trim().min(4).max(60).optional(),
            account_holder: z.string().trim().min(2).max(150).optional(),
            branch: z.string().max(120).optional().nullable(),
            is_active: z.boolean().optional(),
            display_order: z.number().int().optional(),
        })
            .parse(request.body);
        const db = getPool();
        const upd = await db.query(`UPDATE payment_accounts
       SET bank_name = COALESCE($1, bank_name),
           account_number = COALESCE($2, account_number),
           account_holder = COALESCE($3, account_holder),
           branch = COALESCE($4, branch),
           is_active = COALESCE($5, is_active),
           display_order = COALESCE($6, display_order),
           updated_at = NOW()
       WHERE id = $7 RETURNING *`, [
            body.bank_name ?? null,
            body.account_number ?? null,
            body.account_holder ?? null,
            body.branch !== undefined ? body.branch : null,
            body.is_active ?? null,
            body.display_order ?? null,
            Number(id),
        ]);
        if (upd.rows.length === 0) {
            throw new AppError(404, 'PAYMENT_ACCOUNT_NOT_FOUND', 'Rekening tidak ditemukan.');
        }
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'PAYMENT_ACCOUNT_UPDATED',
            resourceType: 'PAYMENT_ACCOUNT',
            resourceId: Number(id),
            newValue: body,
            requestId: request.id,
        });
        return sendSuccess(reply, request, { ...upd.rows[0], id: Number(upd.rows[0].id) });
    });
    app.delete('/admin/payment-accounts/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        // ADM-011: Keep old accounts for history, deactivate instead of hard delete
        const upd = await db.query('UPDATE payment_accounts SET is_active = FALSE, updated_at = NOW() WHERE id = $1 RETURNING id', [Number(id)]);
        if (upd.rows.length === 0) {
            throw new AppError(404, 'PAYMENT_ACCOUNT_NOT_FOUND', 'Rekening tidak ditemukan.');
        }
        return sendSuccess(reply, request, { deactivated: true });
    });
    // GET /admin/invoices
    app.get('/admin/invoices', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const res = await db.query(`SELECT ri.*, b.booking_code, b.room_code_snapshot, u.name AS user_name, u.phone AS user_phone,
              EXISTS(SELECT 1 FROM payments p WHERE p.invoice_id = ri.id AND p.status = 'PENDING') AS has_pending_payment
       FROM rent_invoices ri
       JOIN bookings b ON b.id = ri.booking_id
       JOIN users u ON u.id = b.user_id
       ORDER BY ri.due_date ASC, ri.billing_month ASC`);
        let rows = res.rows.map((inv) => ({
            ...inv,
            id: Number(inv.id),
            booking_id: Number(inv.booking_id),
            amount: Number(inv.amount),
            derived_status: computeInvoiceDerivedStatus(inv),
        }));
        if (q.status) {
            rows = rows.filter((r) => r.status === q.status || r.derived_status === q.status);
        }
        if (q.search && q.search.trim()) {
            const s = q.search.trim().toLowerCase();
            rows = rows.filter((r) => r.invoice_number.toLowerCase().includes(s) ||
                r.user_name.toLowerCase().includes(s) ||
                r.room_code_snapshot.toLowerCase().includes(s));
        }
        return sendSuccess(reply, request, rows);
    });
    // Refunds Admin Workflow (ADM-013: approve, process, fail, reject)
    app.get('/admin/refunds', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const params = [];
        const where = q.status ? 'WHERE r.status = $1' : '';
        if (q.status)
            params.push(q.status);
        const res = await db.query(`SELECT r.*, b.booking_code, b.room_code_snapshot, u.name AS user_name, u.email AS user_email,
              p.payment_type, p.amount AS payment_amount
       FROM refunds r
       JOIN bookings b ON b.id = r.booking_id
       JOIN users u ON u.id = r.requested_by
       JOIN payments p ON p.id = r.payment_id
       ${where}
       ORDER BY r.created_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((rf) => ({
            ...rf,
            id: Number(rf.id),
            payment_id: Number(rf.payment_id),
            booking_id: Number(rf.booking_id),
            amount: Number(rf.amount),
            payment_amount: Number(rf.payment_amount),
        })));
    });
    app.post('/admin/refunds/:id/approve', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({ approved: z.boolean().default(true), reason: z.string().max(400).optional() })
            .parse(request.body ?? {});
        const db = getPool();
        const nextStatus = body.approved ? 'APPROVED' : 'REJECTED';
        const isRejected = !body.approved;
        const upd = await db.query(`UPDATE refunds
       SET status = $1,
           approved_by = $2,
           approved_at = NOW(),
           rejection_reason = CASE WHEN $5 THEN COALESCE($3, 'Ditolak oleh Admin') ELSE rejection_reason END,
           updated_at = NOW()
       WHERE id = $4 AND status IN ('REQUESTED', 'FAILED')
       RETURNING *`, [nextStatus, request.authUser.id, body.reason ?? null, Number(id), isRejected]);
        if (upd.rows.length === 0) {
            throw new AppError(409, 'REFUND_INVALID_STATE', 'Refund tidak ditemukan atau tidak dalam status REQUESTED/FAILED.');
        }
        const rf = upd.rows[0];
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: body.approved ? 'REFUND_APPROVED' : 'REFUND_REJECTED',
            resourceType: 'REFUND',
            resourceId: Number(id),
            newValue: { status: nextStatus, reason: body.reason },
            reason: body.reason ?? null,
            requestId: request.id,
        });
        await createNotification({
            userId: Number(rf.requested_by),
            type: 'REFUND_UPDATED',
            title: body.approved ? 'Permohonan Refund Disetujui' : 'Permohonan Refund Ditolak',
            body: body.approved
                ? `Refund sebesar Rp${Number(rf.amount).toLocaleString('id-ID')} telah disetujui dan menunggu transfer.`
                : `Permohonan refund ditolak: ${body.reason ?? '-'}`,
            referenceType: 'REFUND',
            referenceId: Number(id),
        });
        return sendSuccess(reply, request, { ...rf, id: Number(rf.id), amount: Number(rf.amount) });
    });
    app.post('/admin/refunds/:id/process', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        let transferReference = '';
        let proofFilePath = null;
        if (request.isMultipart()) {
            const parts = request.parts();
            for await (const part of parts) {
                if (part.type === 'file') {
                    const buf = await part.toBuffer();
                    if (buf.length > 0) {
                        const saved = await saveUploadedImage(buf, 'private', 'refunds');
                        proofFilePath = saved.relativePath;
                    }
                }
                else if (part.fieldname === 'transfer_reference') {
                    transferReference = String(part.value ?? '').trim();
                }
            }
        }
        else {
            const body = z
                .object({ transfer_reference: z.string().trim().min(2).max(120) })
                .parse(request.body);
            transferReference = body.transfer_reference;
        }
        if (!transferReference) {
            throw new AppError(422, 'TRANSFER_REFERENCE_REQUIRED', 'Nomor referensi transfer refund wajib diisi.');
        }
        const db = getPool();
        const upd = await db.query(`UPDATE refunds
       SET status = 'REFUNDED',
           processed_by = $1,
           processed_at = NOW(),
           transfer_reference = $2,
           proof_file_path = COALESCE($3, proof_file_path),
           failure_reason = NULL,
           updated_at = NOW()
       WHERE id = $4 AND status IN ('APPROVED', 'PROCESSING', 'FAILED')
       RETURNING *`, [request.authUser.id, transferReference, proofFilePath, Number(id)]);
        if (upd.rows.length === 0) {
            throw new AppError(409, 'REFUND_INVALID_STATE', 'Refund harus disetujui (APPROVED) sebelum diproses.');
        }
        const rf = upd.rows[0];
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'REFUND_PROCESSED',
            resourceType: 'REFUND',
            resourceId: Number(id),
            newValue: { status: 'REFUNDED', transfer_reference: transferReference },
            requestId: request.id,
        });
        await createNotification({
            userId: Number(rf.requested_by),
            type: 'REFUND_COMPLETED',
            title: 'Refund Berhasil Ditransfer',
            body: `Dana refund Rp${Number(rf.amount).toLocaleString('id-ID')} telah ditransfer (Ref: ${transferReference}).`,
            referenceType: 'REFUND',
            referenceId: Number(id),
        });
        return sendSuccess(reply, request, { ...rf, id: Number(rf.id), amount: Number(rf.amount) });
    });
    app.post('/admin/refunds/:id/fail', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const { failure_reason } = z
            .object({ failure_reason: z.string().trim().min(3).max(400) })
            .parse(request.body);
        const db = getPool();
        const upd = await db.query(`UPDATE refunds
       SET status = 'FAILED', failure_reason = $1, processed_by = $2, updated_at = NOW()
       WHERE id = $3 AND status IN ('APPROVED', 'PROCESSING', 'REQUESTED')
       RETURNING *`, [failure_reason, request.authUser.id, Number(id)]);
        if (upd.rows.length === 0) {
            throw new AppError(404, 'REFUND_NOT_FOUND', 'Data refund tidak ditemukan atau sudah selesai.');
        }
        const rf = upd.rows[0];
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'REFUND_FAILED',
            resourceType: 'REFUND',
            resourceId: Number(id),
            newValue: { status: 'FAILED', failure_reason },
            reason: failure_reason,
            requestId: request.id,
        });
        await createNotification({
            userId: Number(rf.requested_by),
            type: 'REFUND_FAILED',
            title: 'Transfer Refund Gagal',
            body: `Transfer refund gagal: ${failure_reason}. Anda dapat memperbarui data rekening tujuan.`,
            referenceType: 'REFUND',
            referenceId: Number(id),
        });
        return sendSuccess(reply, request, { ...rf, id: Number(rf.id), amount: Number(rf.amount) });
    });
    // Admin Facility Reports endpoints (ADM-018)
    app.get('/admin/reports', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [];
        const params = [];
        let idx = 1;
        if (q.status) {
            conds.push(`rep.status = $${idx++}`);
            params.push(q.status);
        }
        if (q.category) {
            conds.push(`rep.category = $${idx++}`);
            params.push(q.category);
        }
        if (q.priority) {
            conds.push(`rep.priority = $${idx++}`);
            params.push(q.priority);
        }
        const whereSql = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        const res = await db.query(`SELECT rep.*, r.room_code, r.title AS room_title, u.name AS reporter_name, u.phone AS reporter_phone
       FROM reports rep
       LEFT JOIN rooms r ON r.id = rep.room_id
       JOIN users u ON u.id = rep.user_id
       ${whereSql}
       ORDER BY CASE rep.priority WHEN 'URGENT' THEN 0 WHEN 'HIGH' THEN 1 WHEN 'MEDIUM' THEN 2 ELSE 3 END, rep.created_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    app.post('/admin/reports/:id/assign', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const { assigned_to, note } = z
            .object({ assigned_to: z.string().trim().min(2).max(150), note: z.string().max(400).optional() })
            .parse(request.body);
        const reportId = Number(id);
        const upd = await withTransaction(async (client) => {
            const currRes = await client.query('SELECT * FROM reports WHERE id = $1 FOR UPDATE', [
                reportId,
            ]);
            if (currRes.rows.length === 0) {
                throw new AppError(404, 'REPORT_NOT_FOUND', 'Laporan tidak ditemukan.');
            }
            const curr = currRes.rows[0];
            const nextStatus = curr.status === 'REPORTED' ? 'PROCESSING' : curr.status;
            const res = await client.query(`UPDATE reports SET assigned_to = $1, status = $2, updated_at = NOW() WHERE id = $3 RETURNING *`, [assigned_to, nextStatus, reportId]);
            await client.query(`INSERT INTO report_status_histories (report_id, from_status, to_status, response, assigned_to, changed_by)
         VALUES ($1, $2, $3, $4, $5, $6)`, [reportId, curr.status, nextStatus, note ?? `Ditugaskan ke ${assigned_to}`, assigned_to, request.authUser.id]);
            await createNotification({
                userId: Number(curr.user_id),
                type: 'REPORT_ASSIGNED',
                title: `Laporan ${curr.report_code} Ditangani`,
                body: `Petugas ${assigned_to} ditugaskan untuk menangani laporan Anda.`,
                referenceType: 'REPORT',
                referenceId: reportId,
            }, client);
            return res.rows[0];
        });
        return sendSuccess(reply, request, { ...upd, id: Number(upd.id) });
    });
    app.patch('/admin/reports/:id/status', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const reportId = Number(id);
        const body = z
            .object({
            status: z.enum(['REPORTED', 'REVIEWED', 'PROCESSING', 'RESOLVED', 'REJECTED_CLOSED']),
            priority: z.enum(['LOW', 'MEDIUM', 'HIGH', 'URGENT']).optional(),
            response: z.string().trim().min(2).max(1000).optional(),
        })
            .parse(request.body);
        const upd = await withTransaction(async (client) => {
            const currRes = await client.query('SELECT * FROM reports WHERE id = $1 FOR UPDATE', [
                reportId,
            ]);
            if (currRes.rows.length === 0) {
                throw new AppError(404, 'REPORT_NOT_FOUND', 'Laporan tidak ditemukan.');
            }
            const curr = currRes.rows[0];
            const isResolved = body.status === 'RESOLVED';
            const res = await client.query(`UPDATE reports
         SET status = $1,
             priority = COALESCE($2, priority),
             resolution_note = COALESCE($3, resolution_note),
             resolved_at = CASE WHEN $5 THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
             updated_at = NOW()
         WHERE id = $4 RETURNING *`, [body.status, body.priority ?? null, body.response ?? null, reportId, isResolved]);
            await client.query(`INSERT INTO report_status_histories (report_id, from_status, to_status, response, assigned_to, changed_by)
         VALUES ($1, $2, $3, $4, $5, $6)`, [
                reportId,
                curr.status,
                body.status,
                body.response ?? `Status diubah menjadi ${body.status}`,
                curr.assigned_to,
                request.authUser.id,
            ]);
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'REPORT_STATUS_UPDATED',
                resourceType: 'REPORT',
                resourceId: reportId,
                oldValue: { status: curr.status },
                newValue: body,
                reason: body.response ?? null,
                requestId: request.id,
            }, client);
            await createNotification({
                userId: Number(curr.user_id),
                type: 'REPORT_STATUS_UPDATED',
                title: `Laporan ${curr.report_code}: ${body.status}`,
                body: body.response ?? `Status laporan diperbarui ke ${body.status}.`,
                referenceType: 'REPORT',
                referenceId: reportId,
            }, client);
            return res.rows[0];
        });
        return sendSuccess(reply, request, { ...upd, id: Number(upd.id) });
    });
}
//# sourceMappingURL=admin.operations.routes.js.map