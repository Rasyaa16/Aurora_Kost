import { getPool, withTransaction } from '../db/pool.js';
import { createNotification, notifyAllAdmins } from '../services/notifications.js';
async function recordJobRun(res) {
    try {
        const db = getPool();
        await db.query(`INSERT INTO scheduler_runs (job_name, status, records_processed, duration_ms, error_message, started_at, finished_at)
       VALUES ($1, $2, $3, $4, $5, NOW() - ($4::int * INTERVAL '1 millisecond'), NOW())`, [res.job_name, res.status, res.records_processed, res.duration_ms, res.error_message ?? null]);
    }
    catch (err) {
        console.error('[scheduler] Failed to record scheduler_runs:', err);
    }
}
/**
 * Job 1: Booking Expiry (PRD 10.4, 20.3, TC-09, TC-18, TC-28)
 * - Finds bookings past reserved_until with has_pending_payment = FALSE
 * - Transitions to EXPIRED, releases room to AVAILABLE
 * - If BOOKING_FEE was VERIFIED (expired during WAITING_FIRST_MONTH_RENT), creates refund record idempotently!
 */
export async function runBookingExpiryJob() {
    const start = Date.now();
    let processed = 0;
    try {
        const db = getPool();
        const candidates = await db.query(`SELECT id FROM bookings
       WHERE status IN ('WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT')
         AND has_pending_payment = FALSE
         AND reserved_until IS NOT NULL
         AND reserved_until <= NOW()`);
        for (const row of candidates.rows) {
            await withTransaction(async (client) => {
                const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
                    row.id,
                ]);
                if (bRes.rows.length === 0)
                    return;
                const b = bRes.rows[0];
                if (!['WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT'].includes(b.status) ||
                    b.has_pending_payment ||
                    !b.reserved_until ||
                    new Date(b.reserved_until) > new Date()) {
                    return;
                }
                // Double check no pending payment exists
                const pendingPay = await client.query(`SELECT id FROM payments WHERE booking_id = $1 AND status = 'PENDING' LIMIT 1`, [b.id]);
                if (pendingPay.rows.length > 0) {
                    await client.query('UPDATE bookings SET has_pending_payment = TRUE WHERE id = $1', [
                        b.id,
                    ]);
                    return;
                }
                await client.query(`UPDATE bookings SET status = 'EXPIRED', updated_at = NOW() WHERE id = $1`, [b.id]);
                await client.query(`UPDATE rooms SET status = 'AVAILABLE', available_since = NOW(), updated_at = NOW() WHERE id = $1`, [b.room_id]);
                await client.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
           VALUES ($1, $2, 'EXPIRED', NULL, 'Melewati batas waktu pembayaran (otomatis oleh sistem).')`, [b.id, b.status]);
                // Check if BOOKING_FEE was VERIFIED (TC-18 / ACC-REF-01)
                const verifiedBf = await client.query(`SELECT * FROM payments
           WHERE booking_id = $1 AND payment_type = 'BOOKING_FEE' AND status = 'VERIFIED'
           LIMIT 1`, [b.id]);
                let refundCreated = false;
                if (verifiedBf.rows.length > 0) {
                    const vp = verifiedBf.rows[0];
                    const existingRef = await client.query('SELECT id FROM refunds WHERE payment_id = $1', [vp.id]);
                    if (existingRef.rows.length === 0) {
                        await client.query(`INSERT INTO refunds (
                payment_id, booking_id, requested_by, amount, reason,
                recipient_bank, recipient_account_number, recipient_account_holder, status
              ) VALUES ($1, $2, $3, $4, $5, 'Menunggu Data Rekening', '-', $6, 'REQUESTED')`, [
                            vp.id,
                            b.id,
                            b.user_id,
                            vp.amount,
                            `Booking ${b.booking_code} expired sebelum pelunasan sewa awal (booking fee terverifikasi).`,
                            vp.sender_name,
                        ]);
                        refundCreated = true;
                    }
                }
                await createNotification({
                    userId: Number(b.user_id),
                    type: 'BOOKING_EXPIRED',
                    title: `Booking ${b.booking_code} Kedaluwarsa`,
                    body: refundCreated
                        ? `Batas waktu pembayaran berakhir. Kamar dilepas dan catatan refund booking fee sebesar Rp${Number(b.booking_fee_snapshot).toLocaleString('id-ID')} telah dibuat.`
                        : `Batas waktu pembayaran berakhir sehingga booking ${b.booking_code} kedaluwarsa dan kamar dilepas.`,
                    referenceType: 'BOOKING',
                    referenceId: Number(b.id),
                    idempotencyKey: `booking-expired:${b.id}`,
                }, client);
                await notifyAllAdmins({
                    type: 'ADMIN_BOOKING_EXPIRED',
                    title: `Booking Expired: ${b.booking_code}`,
                    body: `Kamar ${b.room_code_snapshot} kembali AVAILABLE.${refundCreated ? ' Refund booking fee menunggu proses.' : ''}`,
                    referenceType: 'BOOKING',
                    referenceId: Number(b.id),
                    idempotencyKey: `admin-booking-expired:${b.id}`,
                }, client);
                processed++;
            });
        }
        const res = {
            job_name: 'booking_expiry',
            status: 'SUCCESS',
            records_processed: processed,
            duration_ms: Date.now() - start,
        };
        await recordJobRun(res);
        return res;
    }
    catch (err) {
        const res = {
            job_name: 'booking_expiry',
            status: 'FAILED',
            records_processed: processed,
            duration_ms: Date.now() - start,
            error_message: err?.message ?? String(err),
        };
        await recordJobRun(res);
        return res;
    }
}
/**
 * Job 2: Invoice Reminders (PRD 20.3, ACC-INV-03, TC-28)
 * - Idempotent reminders before due date (H-7, H-1), on due date (H-0), and overdue (H+1, H+3, H+7)
 */
export async function runInvoiceRemindersJob() {
    const start = Date.now();
    let processed = 0;
    try {
        const db = getPool();
        const propRes = await db.query('SELECT reminder_days_before, overdue_reminder_days FROM properties LIMIT 1');
        const beforeDays = propRes.rows[0]?.reminder_days_before ?? [7, 1, 0];
        const overdueDays = propRes.rows[0]?.overdue_reminder_days ?? [1, 3, 7];
        const unpaid = await db.query(`SELECT ri.id, ri.invoice_number, ri.amount, ri.due_date, b.user_id,
              (ri.due_date - CURRENT_DATE) AS days_until_due
       FROM rent_invoices ri
       JOIN bookings b ON b.id = ri.booking_id
       WHERE ri.status = 'UNPAID' AND b.status = 'OCCUPIED'`);
        for (const inv of unpaid.rows) {
            const diff = Number(inv.days_until_due);
            let tag = null;
            let title = '';
            let body = '';
            if (diff >= 0 && beforeDays.includes(diff)) {
                tag = diff === 0 ? 'due-today' : `h-minus-${diff}`;
                title =
                    diff === 0
                        ? `Tagihan Jatuh Tempo Hari Ini (${inv.invoice_number})`
                        : `Pengingat Tagihan H-${diff} (${inv.invoice_number})`;
                body = `Tagihan sewa Rp${Number(inv.amount).toLocaleString('id-ID')} jatuh tempo pada ${String(inv.due_date).slice(0, 10)}.`;
            }
            else if (diff < 0 && overdueDays.includes(Math.abs(diff))) {
                const late = Math.abs(diff);
                tag = `overdue-${late}`;
                title = `Tagihan Terlambat H+${late} (${inv.invoice_number})`;
                body = `Tagihan sebesar Rp${Number(inv.amount).toLocaleString('id-ID')} telah melewati jatuh tempo ${late} hari. Mohon segera lunasi.`;
            }
            if (tag) {
                await createNotification({
                    userId: Number(inv.user_id),
                    type: 'INVOICE_REMINDER',
                    title,
                    body,
                    referenceType: 'RENT_INVOICE',
                    referenceId: Number(inv.id),
                    idempotencyKey: `inv-rem:${inv.id}:${tag}`,
                });
                processed++;
            }
        }
        const res = {
            job_name: 'invoice_reminders',
            status: 'SUCCESS',
            records_processed: processed,
            duration_ms: Date.now() - start,
        };
        await recordJobRun(res);
        return res;
    }
    catch (err) {
        const res = {
            job_name: 'invoice_reminders',
            status: 'FAILED',
            records_processed: processed,
            duration_ms: Date.now() - start,
            error_message: err?.message ?? String(err),
        };
        await recordJobRun(res);
        return res;
    }
}
/**
 * Job 3: Token Cleanup & Content Scheduled Publishing
 */
export async function runMaintenanceJobs() {
    const start = Date.now();
    let processed = 0;
    try {
        const db = getPool();
        const tokRes = await db.query(`DELETE FROM auth_tokens
       WHERE (consumed_at IS NOT NULL OR expires_at < NOW() - INTERVAL '7 days')
       RETURNING id`);
        processed += tokRes.rows.length;
        const pubNews = await db.query(`UPDATE news_posts SET status = 'PUBLISHED', updated_at = NOW()
       WHERE status = 'SCHEDULED' AND published_at IS NOT NULL AND published_at <= NOW()
       RETURNING id`);
        processed += pubNews.rows.length;
        const pubBanners = await db.query(`UPDATE banners SET status = 'PUBLISHED', updated_at = NOW()
       WHERE status = 'SCHEDULED' AND (start_at IS NULL OR start_at <= NOW())
       RETURNING id`);
        processed += pubBanners.rows.length;
        const res = {
            job_name: 'token_and_content_maintenance',
            status: 'SUCCESS',
            records_processed: processed,
            duration_ms: Date.now() - start,
        };
        await recordJobRun(res);
        return res;
    }
    catch (err) {
        const res = {
            job_name: 'token_and_content_maintenance',
            status: 'FAILED',
            records_processed: processed,
            duration_ms: Date.now() - start,
            error_message: err?.message ?? String(err),
        };
        await recordJobRun(res);
        return res;
    }
}
export async function runAllScheduledJobs() {
    return [
        await runBookingExpiryJob(),
        await runInvoiceRemindersJob(),
        await runMaintenanceJobs(),
    ];
}
let intervalHandles = [];
export function startScheduler() {
    stopScheduler();
    // Booking expiry check every 60 seconds
    intervalHandles.push(setInterval(() => {
        void runBookingExpiryJob();
    }, 60_000));
    // Invoice reminders & maintenance every 30 minutes
    intervalHandles.push(setInterval(() => {
        void runInvoiceRemindersJob();
        void runMaintenanceJobs();
    }, 30 * 60_000));
    console.log('[scheduler] Background jobs started (expiry: 60s, reminders/maintenance: 30m).');
}
export function stopScheduler() {
    for (const h of intervalHandles)
        clearInterval(h);
    intervalHandles = [];
}
//# sourceMappingURL=scheduler.js.map