import fs from 'node:fs/promises';
import { z } from 'zod';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireActiveAccount, requireAdmin, requireAuth, requireUser } from '../../middleware/auth.js';
import { recordAdminAudit } from '../../services/audit.js';
import { createNotification, notifyAllAdmins } from '../../services/notifications.js';
import { generateBusinessCode } from '../../utils/crypto.js';
import { resolveStoredFilePath, saveUploadedImage } from '../../utils/fileSecurity.js';
import { AppError, sendSuccess } from '../../utils/response.js';
const CATEGORIES = [
    'LISTRIK',
    'AIR_PLUMBING',
    'AC',
    'FURNITUR',
    'KEBERSIHAN',
    'INTERNET',
    'KEAMANAN',
    'AREA_UMUM',
    'LAINNYA',
];
export async function reportsRoutes(app) {
    // GET /reports
    app.get('/reports', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const db = getPool();
        const isAdmin = request.authUser.role === 'ADMIN';
        const q = request.query;
        const conditions = [];
        const params = [];
        let idx = 1;
        if (!isAdmin) {
            conditions.push(`rep.user_id = $${idx}`);
            params.push(request.authUser.id);
            idx++;
        }
        if (q.status) {
            conditions.push(`rep.status = $${idx}`);
            params.push(q.status);
            idx++;
        }
        if (q.category) {
            conditions.push(`rep.category = $${idx}`);
            params.push(q.category);
            idx++;
        }
        if (q.priority) {
            conditions.push(`rep.priority = $${idx}`);
            params.push(q.priority);
            idx++;
        }
        const whereSql = conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';
        const res = await db.query(`SELECT rep.*, r.room_code, r.title AS room_title, u.name AS reporter_name
       FROM reports rep
       LEFT JOIN rooms r ON r.id = rep.room_id
       JOIN users u ON u.id = rep.user_id
       ${whereSql}
       ORDER BY rep.created_at DESC`, params);
        const reportIds = res.rows.map((r) => Number(r.id));
        const attachmentsMap = {};
        if (reportIds.length > 0) {
            const attRes = await db.query('SELECT id, report_id, mime_type, file_size FROM report_attachments WHERE report_id = ANY($1::bigint[])', [reportIds]);
            for (const a of attRes.rows) {
                const rid = Number(a.report_id);
                if (!attachmentsMap[rid])
                    attachmentsMap[rid] = [];
                attachmentsMap[rid].push({
                    id: Number(a.id),
                    mime_type: a.mime_type,
                    url: `/api/v1/reports/${rid}/attachments/${a.id}`,
                });
            }
        }
        return sendSuccess(reply, request, res.rows.map((r) => ({
            id: Number(r.id),
            report_code: r.report_code,
            room_id: r.room_id ? Number(r.room_id) : null,
            room_code: r.room_code,
            room_title: r.room_title,
            user_id: Number(r.user_id),
            reporter_name: r.reporter_name,
            category: r.category,
            title: r.title,
            description: r.description,
            priority: r.priority,
            status: r.status,
            assigned_to: r.assigned_to,
            resolution_note: r.resolution_note,
            resolved_at: r.resolved_at,
            created_at: r.created_at,
            attachments: attachmentsMap[Number(r.id)] ?? [],
        })));
    });
    // POST /reports (Resident active OR general area per property policy; supports multipart with optional photos OR JSON)
    app.post('/reports', { preHandler: [requireUser] }, async (request, reply) => {
        const userId = request.authUser.id;
        let fields = {};
        const photoBuffers = [];
        if (request.isMultipart()) {
            const parts = request.parts();
            for await (const part of parts) {
                if (part.type === 'file') {
                    const buf = await part.toBuffer();
                    if (buf.length > 0)
                        photoBuffers.push(buf);
                }
                else {
                    fields[part.fieldname] = String(part.value ?? '');
                }
            }
        }
        else {
            const bodyObj = (request.body ?? {});
            for (const [k, v] of Object.entries(bodyObj)) {
                if (v !== undefined && v !== null)
                    fields[k] = String(v);
            }
        }
        if (photoBuffers.length > 3) {
            throw new AppError(422, 'TOO_MANY_PHOTOS', 'Maksimal 3 foto lampiran per laporan.');
        }
        const parsed = z
            .object({
            category: z.enum(CATEGORIES),
            title: z.string().trim().min(4).max(180),
            description: z.string().trim().min(10).max(2000),
            priority: z.enum(['LOW', 'MEDIUM', 'HIGH', 'URGENT']).optional().default('MEDIUM'),
            is_common_area: z.enum(['true', 'false']).optional(),
        })
            .parse(fields);
        const savedAttachments = [];
        for (const buf of photoBuffers) {
            savedAttachments.push(await saveUploadedImage(buf, 'private', 'reports'));
        }
        try {
            const report = await withTransaction(async (client) => {
                const propRes = await client.query('SELECT id, allow_public_area_reports_only_residents FROM properties LIMIT 1');
                const prop = propRes.rows[0];
                const occRes = await client.query(`SELECT id, room_id FROM bookings WHERE user_id = $1 AND status = 'OCCUPIED' LIMIT 1`, [userId]);
                const isResident = occRes.rows.length > 0;
                if (!isResident) {
                    if (prop.allow_public_area_reports_only_residents ||
                        parsed.category !== 'AREA_UMUM') {
                        throw new AppError(403, 'RESIDENT_REQUIRED', 'Laporan fasilitas hanya dapat dibuat oleh penghuni aktif (sudah check-in).');
                    }
                }
                const isCommonArea = parsed.is_common_area === 'true' || parsed.category === 'AREA_UMUM';
                const roomId = isCommonArea ? null : occRes.rows[0]?.room_id ?? null;
                const bookingId = occRes.rows[0]?.id ?? null;
                const reportCode = generateBusinessCode('REP');
                const ins = await client.query(`INSERT INTO reports (
            report_code, property_id, room_id, booking_id, user_id,
            category, title, description, priority, status
          ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'REPORTED')
          RETURNING *`, [
                    reportCode,
                    prop.id,
                    roomId,
                    bookingId,
                    userId,
                    parsed.category,
                    parsed.title,
                    parsed.description,
                    parsed.priority,
                ]);
                const created = ins.rows[0];
                for (const att of savedAttachments) {
                    await client.query(`INSERT INTO report_attachments (report_id, file_path, mime_type, file_size, is_private)
             VALUES ($1, $2, $3, $4, TRUE)`, [created.id, att.relativePath, att.validated.mimeType, att.validated.size]);
                }
                await client.query(`INSERT INTO report_status_histories (report_id, from_status, to_status, response, changed_by)
           VALUES ($1, NULL, 'REPORTED', 'Laporan dikirim oleh penghuni.', $2)`, [created.id, userId]);
                await notifyAllAdmins({
                    type: 'ADMIN_REPORT_CREATED',
                    title: `Laporan Fasilitas Baru: ${reportCode}`,
                    body: `${request.authUser.name}: ${parsed.title}`,
                    referenceType: 'REPORT',
                    referenceId: Number(created.id),
                    idempotencyKey: `admin-report-created:${created.id}`,
                }, client);
                return created;
            });
            return sendSuccess(reply, request, {
                id: Number(report.id),
                report_code: report.report_code,
                status: report.status,
                category: report.category,
                title: report.title,
                created_at: report.created_at,
            }, 201);
        }
        catch (err) {
            for (const att of savedAttachments) {
                await fs.unlink(resolveStoredFilePath(att.relativePath)).catch(() => { });
            }
            throw err;
        }
    });
    // GET /reports/:id
    app.get('/reports/:id', { preHandler: [requireActiveAccount] }, async (request, reply) => {
        const { id } = request.params;
        const reportId = Number(id);
        const db = getPool();
        const res = await db.query(`SELECT rep.*, r.room_code, r.title AS room_title, u.name AS reporter_name, u.phone AS reporter_phone
       FROM reports rep
       LEFT JOIN rooms r ON r.id = rep.room_id
       JOIN users u ON u.id = rep.user_id
       WHERE rep.id = $1`, [reportId]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'REPORT_NOT_FOUND', 'Laporan tidak ditemukan.');
        }
        const rep = res.rows[0];
        if (request.authUser.role !== 'ADMIN' && Number(rep.user_id) !== request.authUser.id) {
            throw new AppError(403, 'FORBIDDEN', 'Anda tidak berhak melihat laporan ini.');
        }
        const attRes = await db.query('SELECT id, mime_type, file_size FROM report_attachments WHERE report_id = $1', [reportId]);
        const histRes = await db.query(`SELECT h.id, h.from_status, h.to_status, h.response, h.assigned_to, h.created_at, u.name AS changed_by_name
       FROM report_status_histories h
       JOIN users u ON u.id = h.changed_by
       WHERE h.report_id = $1 ORDER BY h.created_at ASC`, [reportId]);
        return sendSuccess(reply, request, {
            id: Number(rep.id),
            report_code: rep.report_code,
            room_id: rep.room_id ? Number(rep.room_id) : null,
            room_code: rep.room_code,
            room_title: rep.room_title,
            user_id: Number(rep.user_id),
            reporter_name: rep.reporter_name,
            reporter_phone: rep.reporter_phone,
            category: rep.category,
            title: rep.title,
            description: rep.description,
            priority: rep.priority,
            status: rep.status,
            assigned_to: rep.assigned_to,
            resolution_note: rep.resolution_note,
            resolved_at: rep.resolved_at,
            created_at: rep.created_at,
            attachments: attRes.rows.map((a) => ({
                id: Number(a.id),
                mime_type: a.mime_type,
                url: `/api/v1/reports/${reportId}/attachments/${a.id}`,
            })),
            history: histRes.rows,
        });
    });
    // GET /reports/:id/attachments/:attachmentId (Private authorized file stream)
    app.get('/reports/:id/attachments/:attachmentId', { preHandler: [requireAuth] }, async (request, reply) => {
        const { id, attachmentId } = request.params;
        const db = getPool();
        const res = await db.query(`SELECT rep.user_id, ra.file_path, ra.mime_type
         FROM report_attachments ra
         JOIN reports rep ON rep.id = ra.report_id
         WHERE ra.id = $1 AND rep.id = $2`, [Number(attachmentId), Number(id)]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'ATTACHMENT_NOT_FOUND', 'Lampiran tidak ditemukan.');
        }
        const row = res.rows[0];
        if (request.authUser.role !== 'ADMIN' && Number(row.user_id) !== request.authUser.id) {
            throw new AppError(403, 'FORBIDDEN', 'Akses lampiran ditolak.');
        }
        const fullPath = resolveStoredFilePath(row.file_path);
        const data = await fs.readFile(fullPath).catch(() => null);
        if (!data) {
            throw new AppError(404, 'FILE_NOT_FOUND', 'File tidak ditemukan.');
        }
        reply.header('Content-Type', row.mime_type);
        reply.header('Cache-Control', 'private, no-store');
        return reply.send(data);
    });
    // PATCH /reports/:id (Admin updates status, priority, assignment, response)
    app.patch('/reports/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const reportId = Number(id);
        const body = z
            .object({
            status: z.enum(['REPORTED', 'REVIEWED', 'PROCESSING', 'RESOLVED', 'REJECTED_CLOSED']).optional(),
            priority: z.enum(['LOW', 'MEDIUM', 'HIGH', 'URGENT']).optional(),
            assigned_to: z.string().trim().max(150).optional().nullable(),
            response: z.string().trim().min(2).max(1000).optional(),
        })
            .parse(request.body);
        const updated = await withTransaction(async (client) => {
            const existingRes = await client.query('SELECT * FROM reports WHERE id = $1 FOR UPDATE', [
                reportId,
            ]);
            if (existingRes.rows.length === 0) {
                throw new AppError(404, 'REPORT_NOT_FOUND', 'Laporan tidak ditemukan.');
            }
            const curr = existingRes.rows[0];
            const nextStatus = body.status ?? curr.status;
            const isResolved = nextStatus === 'RESOLVED';
            const updRes = await client.query(`UPDATE reports
         SET status = $1,
             priority = $2,
             assigned_to = $3,
             resolution_note = COALESCE($4, resolution_note),
             resolved_at = CASE WHEN $5 THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
             updated_at = NOW()
         WHERE id = $6
         RETURNING *`, [
                nextStatus,
                body.priority ?? curr.priority,
                body.assigned_to !== undefined ? body.assigned_to : curr.assigned_to,
                body.response ?? null,
                isResolved,
                reportId,
            ]);
            await client.query(`INSERT INTO report_status_histories (report_id, from_status, to_status, response, assigned_to, changed_by)
         VALUES ($1, $2, $3, $4, $5, $6)`, [
                reportId,
                curr.status,
                nextStatus,
                body.response ?? `Status diperbarui ke ${nextStatus}`,
                body.assigned_to !== undefined ? body.assigned_to : curr.assigned_to,
                request.authUser.id,
            ]);
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'REPORT_UPDATED',
                resourceType: 'REPORT',
                resourceId: reportId,
                oldValue: { status: curr.status, priority: curr.priority, assigned_to: curr.assigned_to },
                newValue: { status: nextStatus, priority: body.priority ?? curr.priority, assigned_to: body.assigned_to },
                reason: body.response ?? null,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            await createNotification({
                userId: Number(curr.user_id),
                type: 'REPORT_STATUS_UPDATED',
                title: `Laporan ${curr.report_code}: ${nextStatus}`,
                body: body.response ?? `Status laporan fasilitas Anda diperbarui menjadi ${nextStatus}.`,
                referenceType: 'REPORT',
                referenceId: reportId,
            }, client);
            return updRes.rows[0];
        });
        return sendSuccess(reply, request, {
            ...updated,
            id: Number(updated.id),
            room_id: updated.room_id ? Number(updated.room_id) : null,
            user_id: Number(updated.user_id),
        });
    });
}
//# sourceMappingURL=reports.routes.js.map