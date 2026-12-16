import { z } from 'zod';
import { env } from '../../config/env.js';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireActiveAccount, requireAuth } from '../../middleware/auth.js';
import { generateNumericOtp, hashPassword, sha256Hex, verifyPassword, } from '../../utils/crypto.js';
import { deleteStoredFile, saveUploadedImage } from '../../utils/fileSecurity.js';
import { AppError, sendSuccess } from '../../utils/response.js';
export async function usersRoutes(app) {
    // GET /users/me
    app.get('/users/me', { preHandler: [requireAuth] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT id, name, email, phone, role, account_status, email_verified_at, phone_verified_at,
              avatar_path, last_login_at, created_at
       FROM users WHERE id = $1`, [request.authUser.id]);
        const u = res.rows[0];
        return sendSuccess(reply, request, {
            id: Number(u.id),
            name: u.name,
            email: u.email,
            phone: u.phone,
            role: u.role,
            account_status: u.account_status,
            email_verified: u.email_verified_at !== null,
            email_verified_at: u.email_verified_at,
            phone_verified: u.phone_verified_at !== null,
            phone_verified_at: u.phone_verified_at,
            avatar_url: u.avatar_path ? `/storage/${u.avatar_path}` : null,
            last_login_at: u.last_login_at,
            created_at: u.created_at,
        });
    });
    // GET /users/me/dashboard (USR-009 Section 6.1)
    app.get('/users/me/dashboard', { preHandler: [requireAuth] }, async (request, reply) => {
        const db = getPool();
        const userId = request.authUser.id;
        const activeBookingRes = await db.query(`SELECT b.*, r.room_code, r.title AS room_title, r.floor
       FROM bookings b
       JOIN rooms r ON r.id = b.room_id
       WHERE b.user_id = $1
         AND b.status IN ('WAITING_BOOKING_FEE','WAITING_FIRST_MONTH_RENT','READY_TO_CHECK_IN','OCCUPIED')
       ORDER BY b.created_at DESC LIMIT 1`, [userId]);
        const nextInvoiceRes = await db.query(`SELECT ri.*,
              EXISTS(SELECT 1 FROM payments p WHERE p.invoice_id = ri.id AND p.status = 'PENDING') AS has_pending_payment
       FROM rent_invoices ri
       JOIN bookings b ON b.id = ri.booking_id
       WHERE b.user_id = $1 AND ri.status = 'UNPAID'
       ORDER BY ri.due_date ASC, ri.billing_month ASC
       LIMIT 1`, [userId]);
        const unpaidCountRes = await db.query(`SELECT COUNT(*) AS cnt,
              COUNT(*) FILTER (WHERE ri.due_date < CURRENT_DATE) AS overdue_cnt
       FROM rent_invoices ri
       JOIN bookings b ON b.id = ri.booking_id
       WHERE b.user_id = $1 AND ri.status = 'UNPAID'`, [userId]);
        const pendingPayRes = await db.query(`SELECT COUNT(*) AS cnt FROM payments WHERE user_id = $1 AND status = 'PENDING'`, [userId]);
        const reportStatsRes = await db.query(`SELECT COUNT(*) FILTER (WHERE status IN ('REPORTED','REVIEWED','PROCESSING')) AS active_cnt,
              (SELECT status FROM reports WHERE user_id = $1 ORDER BY created_at DESC LIMIT 1) AS latest_status
       FROM reports WHERE user_id = $1`, [userId]);
        const unreadNotifRes = await db.query(`SELECT COUNT(*) AS cnt FROM notifications WHERE user_id = $1 AND read_at IS NULL`, [userId]);
        const ab = activeBookingRes.rows[0] ?? null;
        return sendSuccess(reply, request, {
            active_booking: ab
                ? {
                    id: Number(ab.id),
                    booking_code: ab.booking_code,
                    room_id: Number(ab.room_id),
                    room_code: ab.room_code_snapshot,
                    room_title: ab.room_title_snapshot,
                    status: ab.status,
                    checkin_date: ab.checkin_date,
                    planned_end_date: ab.planned_end_date,
                    duration_months: ab.duration_months,
                    monthly_price: Number(ab.monthly_price_snapshot),
                    booking_fee: Number(ab.booking_fee_snapshot),
                    reserved_until: ab.reserved_until,
                    has_pending_payment: ab.has_pending_payment,
                }
                : null,
            my_room: ab && ab.status === 'OCCUPIED'
                ? {
                    room_id: Number(ab.room_id),
                    room_code: ab.room_code_snapshot,
                    room_title: ab.room_title_snapshot,
                    room_type: ab.room_type_snapshot,
                    floor: ab.floor,
                    actual_checkin_at: ab.actual_checkin_at,
                    planned_end_date: ab.planned_end_date,
                    monthly_price: Number(ab.monthly_price_snapshot),
                    house_rules: ab.house_rules_snapshot,
                }
                : null,
            payments_summary: {
                pending_verification_count: Number(pendingPayRes.rows[0]?.cnt ?? 0),
            },
            invoices_summary: {
                unpaid_count: Number(unpaidCountRes.rows[0]?.cnt ?? 0),
                overdue_count: Number(unpaidCountRes.rows[0]?.overdue_cnt ?? 0),
                nearest_invoice: nextInvoiceRes.rows[0]
                    ? {
                        id: Number(nextInvoiceRes.rows[0].id),
                        invoice_number: nextInvoiceRes.rows[0].invoice_number,
                        due_date: nextInvoiceRes.rows[0].due_date,
                        amount: Number(nextInvoiceRes.rows[0].amount),
                        has_pending_payment: nextInvoiceRes.rows[0].has_pending_payment,
                    }
                    : null,
            },
            reports_summary: {
                active_count: Number(reportStatsRes.rows[0]?.active_cnt ?? 0),
                latest_status: reportStatsRes.rows[0]?.latest_status ?? null,
            },
            unread_notifications: Number(unreadNotifRes.rows[0]?.cnt ?? 0),
        });
    });
    // PATCH /users/me
    app.patch('/users/me', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const schema = z.object({
            name: z.string().trim().min(2).max(150).optional(),
            email: z.string().trim().email().max(180).optional(),
            phone: z.string().trim().min(8).max(20).optional().nullable(),
        });
        const body = schema.parse(request.body);
        const userId = request.authUser.id;
        const updated = await withTransaction(async (client) => {
            const currentRes = await client.query('SELECT name, email, phone FROM users WHERE id = $1', [userId]);
            const curr = currentRes.rows[0];
            let emailChanged = false;
            let phoneChanged = false;
            const nextEmail = body.email ? body.email.toLowerCase() : curr.email;
            const nextPhone = body.phone !== undefined ? body.phone : curr.phone;
            if (body.email && nextEmail !== curr.email.toLowerCase()) {
                const dup = await client.query('SELECT id FROM users WHERE LOWER(email) = $1 AND id <> $2', [
                    nextEmail,
                    userId,
                ]);
                if (dup.rows.length > 0) {
                    throw new AppError(409, 'EMAIL_EXISTS', 'Email sudah digunakan akun lain.');
                }
                emailChanged = true;
            }
            if (body.phone !== undefined && nextPhone !== curr.phone && nextPhone !== null) {
                const dup = await client.query('SELECT id FROM users WHERE phone = $1 AND id <> $2', [
                    nextPhone,
                    userId,
                ]);
                if (dup.rows.length > 0) {
                    throw new AppError(409, 'PHONE_EXISTS', 'Nomor HP sudah digunakan akun lain.');
                }
                phoneChanged = true;
            }
            const updRes = await client.query(`UPDATE users
         SET name = $1,
             email = $2,
             phone = $3,
             email_verified_at = CASE WHEN $4 THEN NULL ELSE email_verified_at END,
             phone_verified_at = CASE WHEN $5 THEN NULL ELSE phone_verified_at END,
             updated_at = NOW()
         WHERE id = $6
         RETURNING id, name, email, phone, role, account_status, email_verified_at, phone_verified_at, avatar_path`, [body.name ?? curr.name, nextEmail, nextPhone, emailChanged, phoneChanged, userId]);
            let devEmailCode;
            if (emailChanged) {
                const code = generateNumericOtp(6);
                await client.query(`INSERT INTO auth_tokens (user_id, purpose, target_value, token_hash, expires_at)
           VALUES ($1, 'EMAIL_VERIFY', $2, $3, NOW() + INTERVAL '24 hours')`, [userId, nextEmail, sha256Hex(code)]);
                if (env.nodeEnv !== 'production')
                    devEmailCode = code;
            }
            return { user: updRes.rows[0], email_reverification_required: emailChanged, dev_verification_code: devEmailCode };
        });
        return sendSuccess(reply, request, {
            id: Number(updated.user.id),
            name: updated.user.name,
            email: updated.user.email,
            phone: updated.user.phone,
            role: updated.user.role,
            account_status: updated.user.account_status,
            email_verified: updated.user.email_verified_at !== null,
            phone_verified: updated.user.phone_verified_at !== null,
            avatar_url: updated.user.avatar_path ? `/storage/${updated.user.avatar_path}` : null,
            email_reverification_required: updated.email_reverification_required,
            dev_verification_code: updated.dev_verification_code,
        });
    });
    // POST /users/me/avatar
    app.post('/users/me/avatar', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const file = await request.file();
        if (!file) {
            throw new AppError(400, 'FILE_REQUIRED', 'File foto profil wajib diunggah.');
        }
        const buf = await file.toBuffer();
        const saved = await saveUploadedImage(buf, 'public', 'avatars');
        const db = getPool();
        const oldRes = await db.query('SELECT avatar_path FROM users WHERE id = $1', [request.authUser.id]);
        await db.query('UPDATE users SET avatar_path = $1, updated_at = NOW() WHERE id = $2', [
            saved.relativePath,
            request.authUser.id,
        ]);
        await deleteStoredFile(oldRes.rows[0]?.avatar_path);
        return sendSuccess(reply, request, { avatar_url: `/storage/${saved.relativePath}` });
    });
    // PUT /users/me/password (USR-006: verifies current password, optionally revokes other sessions)
    app.put('/users/me/password', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const schema = z.object({
            current_password: z.string().min(1),
            new_password: z.string().min(8).max(128),
            revoke_other_sessions: z.boolean().optional().default(true),
        });
        const body = schema.parse(request.body);
        const userId = request.authUser.id;
        await withTransaction(async (client) => {
            const userRes = await client.query('SELECT password_hash FROM users WHERE id = $1', [userId]);
            if (!verifyPassword(body.current_password, userRes.rows[0].password_hash)) {
                throw new AppError(400, 'INVALID_CURRENT_PASSWORD', 'Password saat ini tidak sesuai.');
            }
            await client.query('UPDATE users SET password_hash = $1, updated_at = NOW() WHERE id = $2', [
                hashPassword(body.new_password),
                userId,
            ]);
            if (body.revoke_other_sessions) {
                await client.query('UPDATE user_sessions SET revoked_at = NOW() WHERE user_id = $1 AND id <> $2 AND revoked_at IS NULL', [userId, request.authUser.sessionId]);
            }
        });
        return sendSuccess(reply, request, { password_updated: true });
    });
    // POST /users/me/verify-phone (USR-003)
    app.post('/users/me/verify-phone', {
        preHandler: [requireActiveAccount],
        config: { rateLimit: { max: 5, timeWindow: '5 minutes' } },
    }, async (request, reply) => {
        const { phone } = z.object({ phone: z.string().trim().min(8).max(20).optional() }).parse(request.body ?? {});
        const db = getPool();
        const userId = request.authUser.id;
        const targetPhone = phone ?? request.authUser.phone;
        if (!targetPhone) {
            throw new AppError(422, 'PHONE_REQUIRED', 'Nomor HP belum diisi pada profil.');
        }
        await db.query(`UPDATE auth_tokens SET consumed_at = NOW()
         WHERE user_id = $1 AND purpose = 'PHONE_VERIFY' AND consumed_at IS NULL`, [userId]);
        const otp = generateNumericOtp(6);
        await db.query(`INSERT INTO auth_tokens (user_id, purpose, target_value, token_hash, expires_at)
         VALUES ($1, 'PHONE_VERIFY', $2, $3, NOW() + INTERVAL '10 minutes')`, [userId, targetPhone, sha256Hex(otp)]);
        return sendSuccess(reply, request, {
            message: 'Kode OTP verifikasi nomor HP telah dikirim (sandbox/provider).',
            phone: targetPhone,
            dev_otp_code: env.nodeEnv !== 'production' ? otp : undefined,
        });
    });
    // POST /users/me/verify-phone/confirm
    app.post('/users/me/verify-phone/confirm', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { otp } = z.object({ otp: z.string().trim().length(6) }).parse(request.body);
        const userId = request.authUser.id;
        await withTransaction(async (client) => {
            const tokRes = await client.query(`SELECT id, target_value, token_hash, expires_at, attempt_count, max_attempts
           FROM auth_tokens
           WHERE user_id = $1 AND purpose = 'PHONE_VERIFY' AND consumed_at IS NULL
           ORDER BY created_at DESC LIMIT 1`, [userId]);
            if (tokRes.rows.length === 0) {
                throw new AppError(400, 'OTP_NOT_FOUND', 'Kode OTP tidak ditemukan.');
            }
            const tok = tokRes.rows[0];
            if (tok.attempt_count >= tok.max_attempts) {
                throw new AppError(429, 'TOO_MANY_ATTEMPTS', 'Batas percobaan OTP terlampaui.');
            }
            if (new Date(tok.expires_at) <= new Date()) {
                throw new AppError(400, 'OTP_EXPIRED', 'Kode OTP telah kedaluwarsa.');
            }
            if (tok.token_hash !== sha256Hex(otp)) {
                await client.query('UPDATE auth_tokens SET attempt_count = attempt_count + 1 WHERE id = $1', [
                    tok.id,
                ]);
                throw new AppError(400, 'INVALID_OTP', 'Kode OTP tidak sesuai.');
            }
            await client.query('UPDATE auth_tokens SET consumed_at = NOW() WHERE id = $1', [tok.id]);
            await client.query(`UPDATE users SET phone = COALESCE($1, phone), phone_verified_at = NOW(), updated_at = NOW()
           WHERE id = $2`, [tok.target_value, userId]);
        });
        return sendSuccess(reply, request, { phone_verified: true });
    });
    // GET /users/me/activity (USR-028)
    app.get('/users/me/activity', { preHandler: [requireAuth] }, async (request, reply) => {
        const db = getPool();
        const userId = request.authUser.id;
        const bookingHist = await db.query(`SELECT h.id, 'BOOKING' AS category, b.booking_code AS ref_code, h.from_status, h.to_status, h.reason AS note, h.created_at
       FROM booking_status_histories h
       JOIN bookings b ON b.id = h.booking_id
       WHERE b.user_id = $1
       ORDER BY h.created_at DESC LIMIT 30`, [userId]);
        const paymentHist = await db.query(`SELECT id, 'PAYMENT' AS category, payment_type AS ref_code, NULL AS from_status, status AS to_status,
              rejection_reason AS note, COALESCE(verified_at, rejected_at, submitted_at) AS created_at
       FROM payments WHERE user_id = $1
       ORDER BY created_at DESC LIMIT 30`, [userId]);
        const reportHist = await db.query(`SELECT h.id, 'REPORT' AS category, r.report_code AS ref_code, h.from_status, h.to_status, h.response AS note, h.created_at
       FROM report_status_histories h
       JOIN reports r ON r.id = h.report_id
       WHERE r.user_id = $1
       ORDER BY h.created_at DESC LIMIT 30`, [userId]);
        const combined = [...bookingHist.rows, ...paymentHist.rows, ...reportHist.rows].sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime());
        return sendSuccess(reply, request, combined.slice(0, 50));
    });
    // POST /users/me/deactivate (USR-030)
    app.post('/users/me/deactivate', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { password, reason } = z
            .object({ password: z.string().min(1), reason: z.string().max(500).optional() })
            .parse(request.body);
        const userId = request.authUser.id;
        await withTransaction(async (client) => {
            const userRes = await client.query('SELECT password_hash FROM users WHERE id = $1', [userId]);
            if (!verifyPassword(password, userRes.rows[0].password_hash)) {
                throw new AppError(400, 'INVALID_PASSWORD', 'Konfirmasi password tidak sesuai.');
            }
            const activeBooking = await client.query(`SELECT id FROM bookings
         WHERE user_id = $1 AND status IN ('WAITING_BOOKING_FEE','WAITING_FIRST_MONTH_RENT','READY_TO_CHECK_IN','OCCUPIED')`, [userId]);
            if (activeBooking.rows.length > 0) {
                throw new AppError(409, 'ACTIVE_BOOKING_EXISTS', 'Akun tidak dapat dinonaktifkan selama masih memiliki booking atau masa huni aktif.');
            }
            await client.query(`UPDATE users
         SET account_status = 'INACTIVE',
             status_reason = $1,
             deactivated_at = NOW(),
             updated_at = NOW()
         WHERE id = $2`, [reason ?? 'Dinonaktifkan oleh pemilik akun', userId]);
            await client.query('UPDATE user_sessions SET revoked_at = NOW() WHERE user_id = $1', [userId]);
        });
        return sendSuccess(reply, request, { deactivated: true });
    });
    // POST /devices
    app.post('/devices', { preHandler: [requireAuth] }, async (request, reply) => {
        const schema = z.object({
            platform: z.enum(['ANDROID', 'IOS', 'WEB']),
            push_token: z.string().min(5).max(500),
            device_name: z.string().max(150).optional(),
            app_version: z.string().max(40).optional(),
        });
        const body = schema.parse(request.body);
        const db = getPool();
        await db.query('UPDATE user_devices SET is_active = FALSE WHERE push_token = $1 AND user_id <> $2', [body.push_token, request.authUser.id]);
        const existing = await db.query('SELECT id FROM user_devices WHERE push_token = $1 AND user_id = $2', [body.push_token, request.authUser.id]);
        let deviceId;
        if (existing.rows.length > 0) {
            deviceId = Number(existing.rows[0].id);
            await db.query(`UPDATE user_devices
         SET is_active = TRUE, last_seen_at = NOW(), device_name = COALESCE($1, device_name), app_version = COALESCE($2, app_version)
         WHERE id = $3`, [body.device_name ?? null, body.app_version ?? null, deviceId]);
        }
        else {
            const ins = await db.query(`INSERT INTO user_devices (user_id, platform, push_token, device_name, app_version)
         VALUES ($1, $2, $3, $4, $5) RETURNING id`, [request.authUser.id, body.platform, body.push_token, body.device_name ?? null, body.app_version ?? null]);
            deviceId = Number(ins.rows[0].id);
        }
        return sendSuccess(reply, request, { id: deviceId, registered: true }, 201);
    });
    // DELETE /devices/:id
    app.delete('/devices/:id', { preHandler: [requireAuth] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const res = await db.query('UPDATE user_devices SET is_active = FALSE WHERE id = $1 AND user_id = $2 RETURNING id', [Number(id), request.authUser.id]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'DEVICE_NOT_FOUND', 'Device token tidak ditemukan.');
        }
        return sendSuccess(reply, request, { deleted: true });
    });
}
//# sourceMappingURL=users.routes.js.map