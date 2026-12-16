import { z } from 'zod';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireActiveAccount, requireUser } from '../../middleware/auth.js';
import { recordAdminAudit } from '../../services/audit.js';
import { createNotification, notifyAllAdmins } from '../../services/notifications.js';
import { generateBusinessCode } from '../../utils/crypto.js';
import { addMonthsClamped, parseIsoDate, todayJakartaYmd } from '../../utils/date.js';
import { AppError, sendSuccess } from '../../utils/response.js';
const createBookingSchema = z.object({
    room_id: z.number().int().positive(),
    checkin_date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
    duration_months: z.number().int().min(1).max(24),
    accept_policies: z.literal(true, {
        errorMap: () => ({ message: 'Anda harus menyetujui kebijakan booking dan pembatalan.' }),
    }),
    idempotency_key: z.string().max(120).optional(),
});
export async function bookingsRoutes(app) {
    // POST /bookings (SYS-002 Atomic booking with SELECT ... FOR UPDATE + partial unique index)
    app.post('/bookings', { preHandler: [requireUser] }, async (request, reply) => {
        const body = createBookingSchema.parse(request.body);
        const idempotencyKey = request.headers['idempotency-key'] ?? body.idempotency_key ?? null;
        const userId = request.authUser.id;
        try {
            parseIsoDate(body.checkin_date);
        }
        catch {
            throw new AppError(422, 'INVALID_DATE', 'Format tanggal check-in tidak valid.');
        }
        const todayYmd = todayJakartaYmd();
        if (body.checkin_date < todayYmd) {
            throw new AppError(422, 'INVALID_CHECKIN_DATE', 'Tanggal masuk tidak boleh lebih awal dari hari ini (WIB).');
        }
        const booking = await withTransaction(async (client) => {
            if (idempotencyKey) {
                const existingIdem = await client.query('SELECT * FROM bookings WHERE user_id = $1 AND idempotency_key = $2', [userId, idempotencyKey]);
                if (existingIdem.rows.length > 0) {
                    return { record: existingIdem.rows[0], created: false };
                }
            }
            // Check 1 active booking per user (BR-BOOK-03)
            const userActive = await client.query(`SELECT id, booking_code FROM bookings
         WHERE user_id = $1
           AND status IN ('WAITING_BOOKING_FEE','WAITING_FIRST_MONTH_RENT','READY_TO_CHECK_IN','OCCUPIED')`, [userId]);
            if (userActive.rows.length > 0) {
                throw new AppError(409, 'USER_HAS_ACTIVE_BOOKING', 'Anda masih memiliki booking aktif. Selesaikan atau batalkan booking tersebut terlebih dahulu.');
            }
            // Lock room row atomically (ACC-BOOK-02 / TC-07)
            const roomRes = await client.query(`SELECT r.*, rt.name AS room_type_name,
                p.booking_fee_deadline_hours, p.first_rent_deadline_days, p.rejection_grace_hours,
                p.monthly_due_day, p.min_duration_months, p.max_duration_months, p.policy_version
         FROM rooms r
         JOIN room_types rt ON rt.id = r.room_type_id
         JOIN properties p ON p.id = r.property_id
         WHERE r.id = $1 AND r.archived_at IS NULL AND r.is_published = TRUE
         FOR UPDATE OF r`, [body.room_id]);
            if (roomRes.rows.length === 0) {
                throw new AppError(404, 'ROOM_NOT_FOUND', 'Kamar tidak ditemukan.');
            }
            const room = roomRes.rows[0];
            if (room.status !== 'AVAILABLE') {
                throw new AppError(409, 'ROOM_NOT_AVAILABLE', 'Kamar sudah tidak tersedia untuk dibooking.');
            }
            if (body.duration_months < room.min_duration_months ||
                body.duration_months > room.max_duration_months) {
                throw new AppError(422, 'INVALID_DURATION', `Durasi sewa harus antara ${room.min_duration_months} hingga ${room.max_duration_months} bulan.`);
            }
            // Also double check active booking on room
            const roomActive = await client.query(`SELECT id FROM bookings
         WHERE room_id = $1
           AND status IN ('WAITING_BOOKING_FEE','WAITING_FIRST_MONTH_RENT','READY_TO_CHECK_IN','OCCUPIED')`, [body.room_id]);
            if (roomActive.rows.length > 0) {
                throw new AppError(409, 'ROOM_NOT_AVAILABLE', 'Kamar sudah dibooking oleh pengguna lain.');
            }
            const bookingFee = Number(room.booking_fee);
            const monthlyPrice = Number(room.monthly_price);
            const plannedEndDate = addMonthsClamped(body.checkin_date, body.duration_months);
            const bfHours = room.booking_fee_deadline_hours_override ?? room.booking_fee_deadline_hours;
            const frDays = room.first_rent_deadline_days_override ?? room.first_rent_deadline_days;
            const dueDay = room.payment_due_day_override ?? room.monthly_due_day;
            // PRD 11.3: Kamar dengan booking fee nol langsung masuk tahap pembayaran sewa awal
            const initialStatus = bookingFee > 0 ? 'WAITING_BOOKING_FEE' : 'WAITING_FIRST_MONTH_RENT';
            const deadlineHours = bookingFee > 0 ? Number(bfHours) : Number(frDays) * 24;
            const bookingCode = generateBusinessCode('AUR');
            let insRes;
            try {
                insRes = await client.query(`INSERT INTO bookings (
            booking_code, property_id, user_id, room_id,
            room_code_snapshot, room_title_snapshot, room_type_snapshot,
            checkin_date, duration_months, planned_end_date,
            monthly_price_snapshot, booking_fee_snapshot, total_first_month_due_snapshot,
            house_rules_snapshot, policy_version_snapshot, payment_due_day_snapshot,
            first_rent_deadline_days_snapshot, rejection_grace_hours_snapshot,
            status, reserved_until, idempotency_key
          ) VALUES (
            $1, $2, $3, $4,
            $5, $6, $7,
            $8, $9, $10,
            $11, $12, $13,
            $14, $15, $16,
            $18, $19,
            $20, NOW() + ($17::int * INTERVAL '1 hour'), $21
          ) RETURNING *`, [
                    bookingCode,
                    room.property_id,
                    userId,
                    room.id,
                    room.room_code,
                    room.title,
                    room.room_type_name,
                    body.checkin_date,
                    body.duration_months,
                    plannedEndDate,
                    monthlyPrice,
                    bookingFee,
                    monthlyPrice, // BR-PAY-02/03: Booking fee does NOT reduce first month rent!
                    room.house_rules,
                    room.policy_version,
                    dueDay,
                    deadlineHours,
                    Number(frDays),
                    room.rejection_grace_hours,
                    initialStatus,
                    idempotencyKey,
                ]);
            }
            catch (err) {
                if (err?.code === '23505') {
                    throw new AppError(409, 'ROOM_NOT_AVAILABLE', 'Kamar sudah tidak tersedia.');
                }
                throw err;
            }
            const createdBooking = insRes.rows[0];
            await client.query(`UPDATE rooms SET status = 'RESERVED', updated_at = NOW() WHERE id = $1`, [
                room.id,
            ]);
            await client.query(`INSERT INTO policy_consents (user_id, consent_type, policy_version, reference_id, ip_address)
         VALUES ($1, 'BOOKING', $2, $3, $4)`, [userId, room.policy_version, createdBooking.id, request.ip]);
            await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
         VALUES ($1, NULL, $2, $3, $4)`, [
                createdBooking.id,
                initialStatus,
                userId,
                bookingFee > 0
                    ? 'Booking dibuat, menunggu pembayaran booking fee.'
                    : 'Booking dibuat tanpa booking fee, menunggu pembayaran sewa bulan pertama.',
            ]);
            await createNotification({
                userId,
                type: 'BOOKING_CREATED',
                title: `Booking ${bookingCode} Berhasil Dibuat`,
                body: bookingFee > 0
                    ? `Kamar ${room.room_code} dikunci untuk Anda. Segera bayar booking fee Rp${bookingFee.toLocaleString('id-ID')} sebelum batas waktu berakhir.`
                    : `Kamar ${room.room_code} dikunci untuk Anda. Silakan lakukan pembayaran sewa bulan pertama Rp${monthlyPrice.toLocaleString('id-ID')}.`,
                referenceType: 'BOOKING',
                referenceId: Number(createdBooking.id),
                idempotencyKey: `booking-created:${createdBooking.id}`,
            }, client);
            await notifyAllAdmins({
                type: 'ADMIN_BOOKING_CREATED',
                title: `Booking Baru: ${bookingCode}`,
                body: `${request.authUser.name} membooking kamar ${room.room_code} (${body.duration_months} bulan).`,
                referenceType: 'BOOKING',
                referenceId: Number(createdBooking.id),
                idempotencyKey: `admin-booking-created:${createdBooking.id}`,
            }, client);
            return { record: createdBooking, created: true };
        });
        return sendSuccess(reply, request, formatBooking(booking.record), booking.created ? 201 : 200);
    });
    // GET /bookings (user's own bookings)
    app.get('/bookings', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const params = [request.authUser.id];
        let where = 'b.user_id = $1';
        if (q.status) {
            params.push(q.status);
            where += ' AND b.status = $2';
        }
        const res = await db.query(`SELECT b.*, r.floor, r.size_m2,
              (SELECT ri.file_path FROM room_images ri WHERE ri.room_id = b.room_id ORDER BY ri.is_cover DESC, ri.sort_order ASC LIMIT 1) AS cover_image_path
       FROM bookings b
       JOIN rooms r ON r.id = b.room_id
       WHERE ${where}
       ORDER BY b.created_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((r) => ({
            ...formatBooking(r),
            floor: r.floor,
            size_m2: Number(r.size_m2),
            cover_image_url: r.cover_image_path ? `/storage/${r.cover_image_path}` : null,
        })));
    });
    // GET /bookings/:id (Owner or Admin)
    app.get('/bookings/:id', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { id } = request.params;
        const bookingId = Number(id);
        const db = getPool();
        const res = await db.query(`SELECT b.*, u.name AS user_name, u.email AS user_email, u.phone AS user_phone,
              r.floor, r.size_m2,
              p.phone AS property_phone, p.whatsapp AS property_whatsapp, p.email AS property_email,
              p.cancellation_policy, p.refund_policy,
              (SELECT ri.file_path FROM room_images ri WHERE ri.room_id = b.room_id ORDER BY ri.is_cover DESC, ri.sort_order ASC LIMIT 1) AS cover_image_path
       FROM bookings b
       JOIN users u ON u.id = b.user_id
       JOIN rooms r ON r.id = b.room_id
       JOIN properties p ON p.id = b.property_id
       WHERE b.id = $1`, [bookingId]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'BOOKING_NOT_FOUND', 'Booking tidak ditemukan.');
        }
        const b = res.rows[0];
        if (request.authUser.role !== 'ADMIN' && Number(b.user_id) !== request.authUser.id) {
            throw new AppError(403, 'FORBIDDEN', 'Anda tidak berhak melihat detail booking ini.');
        }
        const paymentsRes = await db.query(`SELECT id, payment_type, amount, payment_method, sender_name, external_reference,
              status, submitted_at, verified_at, rejected_at, rejection_reason, payment_account_snapshot
       FROM payments WHERE booking_id = $1 ORDER BY submitted_at DESC`, [bookingId]);
        const invoicesRes = await db.query(`SELECT ri.*,
              EXISTS(SELECT 1 FROM payments p WHERE p.invoice_id = ri.id AND p.status = 'PENDING') AS has_pending_payment
       FROM rent_invoices ri WHERE ri.booking_id = $1 ORDER BY ri.billing_month ASC`, [bookingId]);
        const historyRes = await db.query(`SELECT h.id, h.from_status, h.to_status, h.reason, h.created_at, u.name AS changed_by_name
       FROM booking_status_histories h
       LEFT JOIN users u ON u.id = h.changed_by
       WHERE h.booking_id = $1 ORDER BY h.created_at ASC`, [bookingId]);
        const refundsRes = await db.query(`SELECT id, payment_id, amount, reason, recipient_bank, recipient_account_number,
              recipient_account_holder, status, transfer_reference, processed_at, failure_reason, created_at
       FROM refunds WHERE booking_id = $1 ORDER BY created_at DESC`, [bookingId]);
        return sendSuccess(reply, request, {
            ...formatBooking(b),
            user: {
                id: Number(b.user_id),
                name: b.user_name,
                email: b.user_email,
                phone: b.user_phone,
            },
            room: {
                id: Number(b.room_id),
                code: b.room_code_snapshot,
                title: b.room_title_snapshot,
                type: b.room_type_snapshot,
                floor: b.floor,
                size_m2: Number(b.size_m2),
                cover_image_url: b.cover_image_path ? `/storage/${b.cover_image_path}` : null,
            },
            property_contact: {
                phone: b.property_phone,
                whatsapp: b.property_whatsapp,
                email: b.property_email,
            },
            policies: {
                cancellation_policy: b.cancellation_policy,
                refund_policy: b.refund_policy,
            },
            payments: paymentsRes.rows.map((p) => ({
                ...p,
                id: Number(p.id),
                amount: Number(p.amount),
                proof_endpoint: `/api/v1/payments/${p.id}/proof`,
            })),
            invoices: invoicesRes.rows.map((inv) => ({
                ...inv,
                id: Number(inv.id),
                booking_id: Number(inv.booking_id),
                amount: Number(inv.amount),
                derived_status: computeInvoiceDerivedStatus(inv),
            })),
            history: historyRes.rows,
            refunds: refundsRes.rows.map((rf) => ({
                ...rf,
                id: Number(rf.id),
                payment_id: Number(rf.payment_id),
                amount: Number(rf.amount),
            })),
        });
    });
    // GET /bookings/:id/history
    app.get('/bookings/:id/history', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const bRes = await db.query('SELECT user_id FROM bookings WHERE id = $1', [
            Number(id),
        ]);
        if (bRes.rows.length === 0) {
            throw new AppError(404, 'BOOKING_NOT_FOUND', 'Booking tidak ditemukan.');
        }
        if (request.authUser.role !== 'ADMIN' && Number(bRes.rows[0].user_id) !== request.authUser.id) {
            throw new AppError(403, 'FORBIDDEN', 'Akses ditolak.');
        }
        const hist = await db.query(`SELECT h.id, h.from_status, h.to_status, h.reason, h.metadata, h.created_at, u.name AS changed_by_name
       FROM booking_status_histories h
       LEFT JOIN users u ON u.id = h.changed_by
       WHERE h.booking_id = $1 ORDER BY h.created_at ASC`, [Number(id)]);
        return sendSuccess(reply, request, hist.rows);
    });
    // POST /bookings/:id/cancel
    app.post('/bookings/:id/cancel', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { id } = request.params;
        const { reason, create_refund_for_verified } = z
            .object({
            reason: z.string().trim().min(3).max(500),
            create_refund_for_verified: z.boolean().optional().default(false),
        })
            .parse(request.body);
        const bookingId = Number(id);
        const actor = request.authUser;
        const updated = await withTransaction(async (client) => {
            const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
                bookingId,
            ]);
            if (bRes.rows.length === 0) {
                throw new AppError(404, 'BOOKING_NOT_FOUND', 'Booking tidak ditemukan.');
            }
            const b = bRes.rows[0];
            const isAdmin = actor.role === 'ADMIN';
            if (!isAdmin && Number(b.user_id) !== actor.id) {
                throw new AppError(403, 'FORBIDDEN', 'Anda tidak berhak membatalkan booking ini.');
            }
            if (b.status === 'OCCUPIED' || b.status === 'COMPLETED' || b.status === 'EXPIRED' || b.status === 'CANCELLED') {
                throw new AppError(409, 'BOOKING_CANNOT_BE_CANCELLED', `Booking dengan status ${b.status} tidak dapat dibatalkan melalui alur ini.`);
            }
            if (!isAdmin && b.status === 'READY_TO_CHECK_IN') {
                throw new AppError(403, 'ADMIN_CANCELLATION_REQUIRED', 'Pembatalan setelah sewa awal terverifikasi harus diproses oleh Admin.');
            }
            const updRes = await client.query(`UPDATE bookings
         SET status = 'CANCELLED',
             cancellation_reason = $1,
             cancelled_by = $2,
             has_pending_payment = FALSE,
             updated_at = NOW()
         WHERE id = $3
         RETURNING *`, [reason, actor.id, bookingId]);
            await client.query(`UPDATE rooms SET status = 'AVAILABLE', available_since = NOW(), updated_at = NOW() WHERE id = $1`, [b.room_id]);
            await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
         VALUES ($1, $2, 'CANCELLED', $3, $4)`, [bookingId, b.status, actor.id, reason]);
            // PRD 11.5: If Admin cancels & there are verified payments, optionally auto-create refund record
            if (isAdmin && create_refund_for_verified) {
                const verifiedPayments = await client.query(`SELECT p.* FROM payments p WHERE p.booking_id = $1 AND p.status = 'VERIFIED'`, [bookingId]);
                for (const vp of verifiedPayments.rows) {
                    const existingRefund = await client.query('SELECT id FROM refunds WHERE payment_id = $1', [vp.id]);
                    if (existingRefund.rows.length === 0) {
                        await client.query(`INSERT INTO refunds (
                payment_id, booking_id, requested_by, amount, reason,
                recipient_bank, recipient_account_number, recipient_account_holder, status
              ) VALUES ($1, $2, $3, $4, $5, 'Menunggu Data Rekening', '-', $6, 'REQUESTED')`, [
                            vp.id,
                            bookingId,
                            b.user_id,
                            vp.amount,
                            `Pembatalan oleh Admin: ${reason}`,
                            vp.sender_name,
                        ]);
                    }
                }
            }
            if (isAdmin) {
                await recordAdminAudit({
                    actorUserId: actor.id,
                    action: 'BOOKING_CANCELLED',
                    resourceType: 'BOOKING',
                    resourceId: bookingId,
                    oldValue: { status: b.status },
                    newValue: { status: 'CANCELLED', reason },
                    reason,
                    requestId: request.id,
                    ipAddress: request.ip,
                }, client);
            }
            await createNotification({
                userId: Number(b.user_id),
                type: 'BOOKING_CANCELLED',
                title: `Booking ${b.booking_code} Dibatalkan`,
                body: `Booking dibatalkan. Alasan: ${reason}`,
                referenceType: 'BOOKING',
                referenceId: bookingId,
                idempotencyKey: `booking-cancelled:${bookingId}`,
            }, client);
            return updRes.rows[0];
        });
        return sendSuccess(reply, request, formatBooking(updated));
    });
}
export function computeInvoiceDerivedStatus(inv) {
    if (inv.status === 'PAID' || inv.status === 'CANCELLED')
        return inv.status;
    if (inv.has_pending_payment)
        return 'PAYMENT_PENDING';
    const dueStr = inv.due_date instanceof Date ? inv.due_date.toISOString().slice(0, 10) : String(inv.due_date).slice(0, 10);
    if (dueStr < todayJakartaYmd())
        return 'OVERDUE';
    return 'UNPAID';
}
export function formatBooking(b) {
    return {
        id: Number(b.id),
        booking_code: b.booking_code,
        property_id: Number(b.property_id),
        user_id: Number(b.user_id),
        room_id: Number(b.room_id),
        room_code: b.room_code_snapshot,
        room_title: b.room_title_snapshot,
        room_type: b.room_type_snapshot,
        checkin_date: b.checkin_date instanceof Date ? b.checkin_date.toISOString().slice(0, 10) : String(b.checkin_date).slice(0, 10),
        duration_months: Number(b.duration_months),
        planned_end_date: b.planned_end_date instanceof Date
            ? b.planned_end_date.toISOString().slice(0, 10)
            : String(b.planned_end_date).slice(0, 10),
        actual_checkin_at: b.actual_checkin_at,
        actual_checkout_at: b.actual_checkout_at,
        monthly_price_snapshot: Number(b.monthly_price_snapshot),
        booking_fee_snapshot: Number(b.booking_fee_snapshot),
        total_first_month_due_snapshot: Number(b.total_first_month_due_snapshot),
        house_rules_snapshot: b.house_rules_snapshot,
        policy_version_snapshot: b.policy_version_snapshot,
        payment_due_day_snapshot: Number(b.payment_due_day_snapshot),
        status: b.status,
        reserved_until: b.reserved_until,
        has_pending_payment: Boolean(b.has_pending_payment),
        cancellation_reason: b.cancellation_reason,
        created_at: b.created_at,
        updated_at: b.updated_at,
    };
}
//# sourceMappingURL=bookings.routes.js.map