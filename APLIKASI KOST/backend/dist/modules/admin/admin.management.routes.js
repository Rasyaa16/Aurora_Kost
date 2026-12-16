import fs from 'node:fs/promises';
import path from 'node:path';
import ExcelJS from 'exceljs';
import PDFDocument from 'pdfkit';
import { z } from 'zod';
import { env } from '../../config/env.js';
import { getPool, withTransaction } from '../../db/pool.js';
import { runAllScheduledJobs } from '../../jobs/scheduler.js';
import { requireAdmin } from '../../middleware/auth.js';
import { recordAdminAudit } from '../../services/audit.js';
import { generateOpaqueToken, hashPassword, sha256Hex } from '../../utils/crypto.js';
import { resolveStoredFilePath, saveUploadedImage } from '../../utils/fileSecurity.js';
import { AppError, sendSuccess } from '../../utils/response.js';
export async function adminManagementRoutes(app) {
    // GET /admin/tenants (ADM-014, ADM-015: Tenants derived from Users + OCCUPIED/COMPLETED bookings)
    app.get('/admin/tenants', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const res = await db.query(`SELECT b.id AS booking_id, b.booking_code, b.status AS booking_status,
              b.checkin_date, b.planned_end_date, b.actual_checkin_at, b.actual_checkout_at,
              b.monthly_price_snapshot,
              r.id AS room_id, r.room_code, r.title AS room_title,
              u.id AS user_id, u.name, u.email, u.phone, u.account_status,
              (SELECT COUNT(*) FROM rent_invoices ri WHERE ri.booking_id = b.id AND ri.status = 'UNPAID' AND ri.due_date < CURRENT_DATE) AS overdue_count,
              (SELECT COALESCE(SUM(ri.amount), 0) FROM rent_invoices ri WHERE ri.booking_id = b.id AND ri.status = 'UNPAID') AS unpaid_total
       FROM bookings b
       JOIN users u ON u.id = b.user_id
       JOIN rooms r ON r.id = b.room_id
       WHERE b.status IN ('OCCUPIED', 'COMPLETED')
       ORDER BY CASE WHEN b.status = 'OCCUPIED' THEN 0 ELSE 1 END, b.actual_checkin_at DESC NULLS LAST`);
        let items = res.rows.map((row) => ({
            booking_id: Number(row.booking_id),
            booking_code: row.booking_code,
            booking_status: row.booking_status,
            checkin_date: row.checkin_date,
            planned_end_date: row.planned_end_date,
            actual_checkin_at: row.actual_checkin_at,
            actual_checkout_at: row.actual_checkout_at,
            monthly_price: Number(row.monthly_price_snapshot),
            room_id: Number(row.room_id),
            room_code: row.room_code,
            room_title: row.room_title,
            user_id: Number(row.user_id),
            name: row.name,
            email: row.email,
            phone: row.phone,
            account_status: row.account_status,
            overdue_count: Number(row.overdue_count),
            unpaid_total: Number(row.unpaid_total),
        }));
        if (q.status)
            items = items.filter((i) => i.booking_status === q.status);
        if (q.account_status)
            items = items.filter((i) => i.account_status === q.account_status);
        if (q.has_overdue === 'true')
            items = items.filter((i) => i.overdue_count > 0);
        if (q.search && q.search.trim()) {
            const s = q.search.trim().toLowerCase();
            items = items.filter((i) => i.name.toLowerCase().includes(s) ||
                i.email.toLowerCase().includes(s) ||
                (i.phone ?? '').toLowerCase().includes(s) ||
                i.room_code.toLowerCase().includes(s) ||
                i.booking_code.toLowerCase().includes(s));
        }
        return sendSuccess(reply, request, items);
    });
    // GET /admin/users (ADM-016)
    app.get('/admin/users', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [];
        const params = [];
        let idx = 1;
        if (q.role) {
            conds.push(`role = $${idx++}`);
            params.push(q.role);
        }
        if (q.account_status) {
            conds.push(`account_status = $${idx++}`);
            params.push(q.account_status);
        }
        if (q.search && q.search.trim()) {
            conds.push(`(LOWER(name) LIKE $${idx} OR LOWER(email) LIKE $${idx} OR COALESCE(phone, '') LIKE $${idx})`);
            params.push(`%${q.search.trim().toLowerCase()}%`);
            idx++;
        }
        const whereSql = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        const res = await db.query(`SELECT id, name, email, phone, role, account_status, status_reason, email_verified_at, phone_verified_at, last_login_at, created_at
       FROM users ${whereSql} ORDER BY created_at DESC`, params);
        return sendSuccess(reply, request, res.rows.map((u) => ({
            ...u,
            id: Number(u.id),
            email_verified: u.email_verified_at !== null,
            phone_verified: u.phone_verified_at !== null,
        })));
    });
    // PATCH /admin/users/:id/status (ADM-016: ACTIVE / SUSPENDED / INACTIVE + audit + revoke sessions)
    app.patch('/admin/users/:id/status', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const targetId = Number(id);
        const body = z
            .object({
            account_status: z.enum(['ACTIVE', 'SUSPENDED', 'INACTIVE']),
            reason: z.string().trim().min(3).max(500),
        })
            .parse(request.body);
        if (targetId === request.authUser.id && body.account_status !== 'ACTIVE') {
            throw new AppError(409, 'CANNOT_DISABLE_SELF', 'Admin tidak dapat menonaktifkan akun sendiri.');
        }
        const updated = await withTransaction(async (client) => {
            const currRes = await client.query('SELECT * FROM users WHERE id = $1 FOR UPDATE', [
                targetId,
            ]);
            if (currRes.rows.length === 0) {
                throw new AppError(404, 'USER_NOT_FOUND', 'Pengguna tidak ditemukan.');
            }
            const curr = currRes.rows[0];
            const upd = await client.query(`UPDATE users SET account_status = $1, status_reason = $2, updated_at = NOW() WHERE id = $3 RETURNING id, name, email, role, account_status, status_reason`, [body.account_status, body.reason, targetId]);
            if (body.account_status !== 'ACTIVE') {
                await client.query('UPDATE user_sessions SET revoked_at = NOW() WHERE user_id = $1 AND revoked_at IS NULL', [targetId]);
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'USER_STATUS_UPDATED',
                resourceType: 'USER',
                resourceId: targetId,
                oldValue: { account_status: curr.account_status },
                newValue: { account_status: body.account_status, reason: body.reason },
                reason: body.reason,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            return upd.rows[0];
        });
        return sendSuccess(reply, request, { ...updated, id: Number(updated.id) });
    });
    // POST /admin/users/:id/trigger-password-reset (ADM-016: Admin triggers reset token without knowing password)
    app.post('/admin/users/:id/trigger-password-reset', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const targetId = Number(id);
        const db = getPool();
        const userRes = await db.query('SELECT id, email FROM users WHERE id = $1', [targetId]);
        if (userRes.rows.length === 0) {
            throw new AppError(404, 'USER_NOT_FOUND', 'Pengguna tidak ditemukan.');
        }
        const rawToken = generateOpaqueToken(24);
        await db.query(`INSERT INTO auth_tokens (user_id, purpose, target_value, token_hash, expires_at)
         VALUES ($1, 'PASSWORD_RESET', $2, $3, NOW() + INTERVAL '30 minutes')`, [targetId, userRes.rows[0].email, sha256Hex(rawToken)]);
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'USER_PASSWORD_RESET_TRIGGERED',
            resourceType: 'USER',
            resourceId: targetId,
            requestId: request.id,
        });
        return sendSuccess(reply, request, {
            triggered: true,
            dev_reset_token: env.nodeEnv !== 'production' ? rawToken : undefined,
        });
    });
    // POST /admin/admins/invite (ADM-017: Provision new Admin securely + audit)
    app.post('/admin/admins/invite', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            name: z.string().trim().min(2).max(150),
            email: z.string().trim().email(),
            phone: z.string().trim().min(8).max(20).optional().nullable(),
            temporary_password: z.string().min(10).max(128),
        })
            .parse(request.body);
        const created = await withTransaction(async (client) => {
            const dup = await client.query('SELECT id FROM users WHERE LOWER(email) = $1', [
                body.email.toLowerCase(),
            ]);
            if (dup.rows.length > 0) {
                throw new AppError(409, 'EMAIL_EXISTS', 'Email sudah terdaftar.');
            }
            const ins = await client.query(`INSERT INTO users (name, email, phone, password_hash, role, account_status, email_verified_at)
         VALUES ($1, $2, $3, $4, 'ADMIN', 'ACTIVE', NOW())
         RETURNING id, name, email, phone, role, account_status`, [body.name, body.email.toLowerCase(), body.phone ?? null, hashPassword(body.temporary_password)]);
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'ADMIN_PROVISIONED',
                resourceType: 'USER',
                resourceId: Number(ins.rows[0].id),
                newValue: { email: body.email.toLowerCase(), role: 'ADMIN' },
                requestId: request.id,
            }, client);
            return ins.rows[0];
        });
        return sendSuccess(reply, request, { ...created, id: Number(created.id) }, 201);
    });
    // BANNERS CRUD (ADM-019)
    app.get('/admin/banners', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM banners ORDER BY sort_order ASC, id DESC');
        return sendSuccess(reply, request, res.rows.map((b) => ({ ...b, id: Number(b.id), image_url: `/storage/${b.image_path}` })));
    });
    app.post('/admin/banners', { preHandler: [requireAdmin] }, async (request, reply) => {
        let fields = {};
        let fileBuf = null;
        if (request.isMultipart()) {
            for await (const part of request.parts()) {
                if (part.type === 'file')
                    fileBuf = await part.toBuffer();
                else
                    fields[part.fieldname] = String(part.value ?? '');
            }
        }
        else {
            fields = (request.body ?? {});
        }
        let imagePath = fields.image_path || 'public/banners/banner-welcome.png';
        if (fileBuf && fileBuf.length > 0) {
            const saved = await saveUploadedImage(fileBuf, 'public', 'banners');
            imagePath = saved.relativePath;
        }
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const ins = await db.query(`INSERT INTO banners (property_id, title, description, image_path, button_label, target_type, target_value, audience, status, sort_order, is_active, created_by)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) RETURNING *`, [
            propRes.rows[0].id,
            fields.title ?? 'Banner Aurora Kost',
            fields.description ?? null,
            imagePath,
            fields.button_label ?? null,
            fields.target_type ?? 'INTERNAL',
            fields.target_value ?? '/rooms',
            fields.audience ?? 'ALL',
            fields.status ?? 'PUBLISHED',
            Number(fields.sort_order ?? 0),
            fields.is_active !== 'false',
            request.authUser.id,
        ]);
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'BANNER_CREATED',
            resourceType: 'BANNER',
            resourceId: Number(ins.rows[0].id),
            newValue: { title: ins.rows[0].title },
            requestId: request.id,
        });
        return sendSuccess(reply, request, { ...ins.rows[0], id: Number(ins.rows[0].id), image_url: `/storage/${ins.rows[0].image_path}` }, 201);
    });
    app.patch('/admin/banners/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            title: z.string().min(2).max(160).optional(),
            description: z.string().optional().nullable(),
            button_label: z.string().optional().nullable(),
            target_type: z.enum(['INTERNAL', 'ROOM', 'EXTERNAL_URL', 'NONE']).optional(),
            target_value: z.string().optional().nullable(),
            audience: z.enum(['PUBLIC', 'RESIDENTS', 'ALL']).optional(),
            status: z.enum(['DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED']).optional(),
            is_active: z.boolean().optional(),
            sort_order: z.number().int().optional(),
        })
            .parse(request.body);
        const db = getPool();
        const upd = await db.query(`UPDATE banners
       SET title = COALESCE($1, title),
           description = COALESCE($2, description),
           button_label = COALESCE($3, button_label),
           target_type = COALESCE($4, target_type),
           target_value = COALESCE($5, target_value),
           audience = COALESCE($6, audience),
           status = COALESCE($7, status),
           is_active = COALESCE($8, is_active),
           sort_order = COALESCE($9, sort_order),
           updated_at = NOW()
       WHERE id = $10 RETURNING *`, [
            body.title ?? null,
            body.description !== undefined ? body.description : null,
            body.button_label !== undefined ? body.button_label : null,
            body.target_type ?? null,
            body.target_value !== undefined ? body.target_value : null,
            body.audience ?? null,
            body.status ?? null,
            body.is_active ?? null,
            body.sort_order ?? null,
            Number(id),
        ]);
        if (upd.rows.length === 0)
            throw new AppError(404, 'BANNER_NOT_FOUND', 'Banner tidak ditemukan.');
        return sendSuccess(reply, request, { ...upd.rows[0], id: Number(upd.rows[0].id) });
    });
    app.delete('/admin/banners/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        await db.query('DELETE FROM banners WHERE id = $1', [Number(id)]);
        return sendSuccess(reply, request, { deleted: true });
    });
    // NEWS POSTS CRUD (ADM-021)
    app.get('/admin/news', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM news_posts ORDER BY created_at DESC');
        return sendSuccess(reply, request, res.rows.map((n) => ({
            ...n,
            id: Number(n.id),
            thumbnail_url: n.thumbnail_path ? `/storage/${n.thumbnail_path}` : null,
        })));
    });
    app.post('/admin/news', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            title: z.string().trim().min(3).max(200),
            summary: z.string().trim().min(5).max(500),
            content: z.string().trim().min(10),
            status: z.enum(['DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED']).default('PUBLISHED'),
            published_at: z.string().optional().nullable(),
        })
            .parse(request.body);
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const slug = `${body.title
            .toLowerCase()
            .replace(/[^a-z0-9]+/g, '-')
            .replace(/(^-|-$)/g, '')}-${Date.now().toString(36)}`;
        const isPublished = body.status === 'PUBLISHED';
        const ins = await db.query(`INSERT INTO news_posts (property_id, title, slug, summary, content, thumbnail_path, author_id, status, published_at)
       VALUES ($1,$2,$3,$4,$5,'public/news/news-tips.png',$6,$7, COALESCE($8::timestamptz, CASE WHEN $9 THEN NOW() ELSE NULL END))
       RETURNING *`, [
            propRes.rows[0].id,
            body.title,
            slug,
            body.summary,
            body.content,
            request.authUser.id,
            body.status,
            body.published_at ?? null,
            isPublished,
        ]);
        return sendSuccess(reply, request, { ...ins.rows[0], id: Number(ins.rows[0].id) }, 201);
    });
    app.patch('/admin/news/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            title: z.string().trim().min(3).max(200).optional(),
            summary: z.string().trim().min(5).max(500).optional(),
            content: z.string().trim().min(10).optional(),
            status: z.enum(['DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED']).optional(),
        })
            .parse(request.body);
        const db = getPool();
        const isPublished = body.status === 'PUBLISHED';
        const upd = await db.query(`UPDATE news_posts
       SET title = COALESCE($1, title),
           summary = COALESCE($2, summary),
           content = COALESCE($3, content),
           status = COALESCE($4, status),
           published_at = CASE WHEN $6 AND published_at IS NULL THEN NOW() ELSE published_at END,
           updated_at = NOW()
       WHERE id = $5 RETURNING *`, [body.title ?? null, body.summary ?? null, body.content ?? null, body.status ?? null, Number(id), isPublished]);
        if (upd.rows.length === 0)
            throw new AppError(404, 'NEWS_NOT_FOUND', 'Berita tidak ditemukan.');
        return sendSuccess(reply, request, { ...upd.rows[0], id: Number(upd.rows[0].id) });
    });
    app.delete('/admin/news/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        await db.query('DELETE FROM news_posts WHERE id = $1', [Number(id)]);
        return sendSuccess(reply, request, { deleted: true });
    });
    // ANNOUNCEMENTS CRUD (ADM-022)
    app.get('/admin/announcements', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM announcements ORDER BY created_at DESC');
        return sendSuccess(reply, request, res.rows.map((a) => ({ ...a, id: Number(a.id) })));
    });
    app.post('/admin/announcements', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            title: z.string().trim().min(3).max(200),
            content: z.string().trim().min(5),
            audience: z.enum(['PUBLIC', 'RESIDENTS', 'ALL']).default('ALL'),
            priority: z.enum(['LOW', 'NORMAL', 'HIGH', 'URGENT']).default('NORMAL'),
            status: z.enum(['DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED']).default('PUBLISHED'),
            is_active: z.boolean().default(true),
        })
            .parse(request.body);
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const ins = await db.query(`INSERT INTO announcements (property_id, title, content, audience, priority, status, is_active, created_by)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8) RETURNING *`, [
            propRes.rows[0].id,
            body.title,
            body.content,
            body.audience,
            body.priority,
            body.status,
            body.is_active,
            request.authUser.id,
        ]);
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'ANNOUNCEMENT_CREATED',
            resourceType: 'ANNOUNCEMENT',
            resourceId: Number(ins.rows[0].id),
            newValue: body,
            requestId: request.id,
        });
        return sendSuccess(reply, request, { ...ins.rows[0], id: Number(ins.rows[0].id) }, 201);
    });
    app.patch('/admin/announcements/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            title: z.string().min(3).max(200).optional(),
            content: z.string().min(5).optional(),
            audience: z.enum(['PUBLIC', 'RESIDENTS', 'ALL']).optional(),
            priority: z.enum(['LOW', 'NORMAL', 'HIGH', 'URGENT']).optional(),
            status: z.enum(['DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED']).optional(),
            is_active: z.boolean().optional(),
        })
            .parse(request.body);
        const db = getPool();
        const upd = await db.query(`UPDATE announcements
       SET title = COALESCE($1, title),
           content = COALESCE($2, content),
           audience = COALESCE($3, audience),
           priority = COALESCE($4, priority),
           status = COALESCE($5, status),
           is_active = COALESCE($6, is_active),
           updated_at = NOW()
       WHERE id = $7 RETURNING *`, [
            body.title ?? null,
            body.content ?? null,
            body.audience ?? null,
            body.priority ?? null,
            body.status ?? null,
            body.is_active ?? null,
            Number(id),
        ]);
        if (upd.rows.length === 0)
            throw new AppError(404, 'ANNOUNCEMENT_NOT_FOUND', 'Pengumuman tidak ditemukan.');
        return sendSuccess(reply, request, { ...upd.rows[0], id: Number(upd.rows[0].id) });
    });
    app.delete('/admin/announcements/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        await db.query('DELETE FROM announcements WHERE id = $1', [Number(id)]);
        return sendSuccess(reply, request, { deleted: true });
    });
    // PROPERTY PROFILE & SETTINGS (ADM-023, ADM-024, ADM-025, ADM-026, ADM-033)
    app.get('/admin/property', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM properties ORDER BY id ASC LIMIT 1');
        const p = res.rows[0];
        return sendSuccess(reply, request, {
            ...p,
            id: Number(p.id),
            default_booking_fee: Number(p.default_booking_fee),
        });
    });
    app.patch('/admin/property', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            name: z.string().min(2).max(150).optional(),
            tagline: z.string().max(200).optional(),
            address: z.string().optional(),
            city: z.string().optional(),
            province: z.string().optional(),
            phone: z.string().optional(),
            whatsapp: z.string().optional(),
            email: z.string().email().optional(),
            description: z.string().optional(),
            location_notes: z.string().optional(),
            default_booking_fee: z.number().min(0).optional(),
            booking_fee_deadline_hours: z.number().int().min(1).optional(),
            first_rent_deadline_days: z.number().int().min(1).optional(),
            rejection_grace_hours: z.number().int().min(1).optional(),
            min_duration_months: z.number().int().min(1).max(24).optional(),
            max_duration_months: z.number().int().min(1).max(24).optional(),
            monthly_due_day: z.number().int().min(1).max(31).optional(),
            checkin_time: z.string().optional(),
            checkout_time: z.string().optional(),
            general_rules: z.string().optional(),
            booking_policy: z.string().optional(),
            cancellation_policy: z.string().optional(),
            refund_policy: z.string().optional(),
            terms_of_service: z.string().optional(),
            privacy_policy: z.string().optional(),
            faq_items: z.array(z.object({ question: z.string(), answer: z.string() })).optional(),
        })
            .parse(request.body);
        const db = getPool();
        const currRes = await db.query('SELECT * FROM properties ORDER BY id ASC LIMIT 1');
        const curr = currRes.rows[0];
        const upd = await db.query(`UPDATE properties
       SET name = $1, tagline = $2, address = $3, city = $4, province = $5,
           phone = $6, whatsapp = $7, email = $8, description = $9, location_notes = $10,
           default_booking_fee = $11, booking_fee_deadline_hours = $12, first_rent_deadline_days = $13,
           rejection_grace_hours = $14, min_duration_months = $15, max_duration_months = $16,
           monthly_due_day = $17, checkin_time = $18, checkout_time = $19,
           general_rules = $20, booking_policy = $21, cancellation_policy = $22, refund_policy = $23,
           terms_of_service = $24, privacy_policy = $25, faq_items = $26::jsonb,
           updated_at = NOW()
       WHERE id = $27 RETURNING *`, [
            body.name ?? curr.name,
            body.tagline ?? curr.tagline,
            body.address ?? curr.address,
            body.city ?? curr.city,
            body.province ?? curr.province,
            body.phone ?? curr.phone,
            body.whatsapp ?? curr.whatsapp,
            body.email ?? curr.email,
            body.description ?? curr.description,
            body.location_notes ?? curr.location_notes,
            body.default_booking_fee ?? curr.default_booking_fee,
            body.booking_fee_deadline_hours ?? curr.booking_fee_deadline_hours,
            body.first_rent_deadline_days ?? curr.first_rent_deadline_days,
            body.rejection_grace_hours ?? curr.rejection_grace_hours,
            body.min_duration_months ?? curr.min_duration_months,
            body.max_duration_months ?? curr.max_duration_months,
            body.monthly_due_day ?? curr.monthly_due_day,
            body.checkin_time ?? curr.checkin_time,
            body.checkout_time ?? curr.checkout_time,
            body.general_rules ?? curr.general_rules,
            body.booking_policy ?? curr.booking_policy,
            body.cancellation_policy ?? curr.cancellation_policy,
            body.refund_policy ?? curr.refund_policy,
            body.terms_of_service ?? curr.terms_of_service,
            JSON.stringify(body.faq_items ?? curr.faq_items),
            curr.id,
        ]);
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'PROPERTY_SETTINGS_UPDATED',
            resourceType: 'PROPERTY',
            resourceId: Number(curr.id),
            newValue: body,
            requestId: request.id,
            ipAddress: request.ip,
        });
        return sendSuccess(reply, request, {
            ...upd.rows[0],
            id: Number(upd.rows[0].id),
            default_booking_fee: Number(upd.rows[0].default_booking_fee),
        });
    });
    app.get('/admin/property/hours', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM property_operating_hours ORDER BY weekday ASC');
        return sendSuccess(reply, request, res.rows);
    });
    app.post('/admin/property/hours', { preHandler: [requireAdmin] }, async (request, reply) => {
        const items = z
            .array(z.object({
            weekday: z.number().int().min(0).max(6),
            open_time: z.string().nullable().optional(),
            close_time: z.string().nullable().optional(),
            is_closed: z.boolean().default(false),
            note: z.string().max(255).nullable().optional(),
        }))
            .parse(request.body);
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const propertyId = propRes.rows[0].id;
        for (const item of items) {
            await db.query(`INSERT INTO property_operating_hours (property_id, weekday, open_time, close_time, is_closed, note)
         VALUES ($1, $2, $3, $4, $5, $6)
         ON CONFLICT (property_id, weekday)
         DO UPDATE SET open_time = EXCLUDED.open_time, close_time = EXCLUDED.close_time,
                       is_closed = EXCLUDED.is_closed, note = EXCLUDED.note`, [propertyId, item.weekday, item.open_time ?? null, item.close_time ?? null, item.is_closed, item.note ?? null]);
        }
        const updated = await db.query('SELECT * FROM property_operating_hours ORDER BY weekday ASC');
        return sendSuccess(reply, request, updated.rows);
    });
    // AUDIT LOGS (ADM-028)
    app.get('/admin/audit-logs', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [];
        const params = [];
        let idx = 1;
        if (q.action) {
            conds.push(`a.action = $${idx++}`);
            params.push(q.action);
        }
        if (q.resource_type) {
            conds.push(`a.resource_type = $${idx++}`);
            params.push(q.resource_type);
        }
        const limit = Math.min(Math.max(Number(q.limit ?? 50), 1), 200);
        const whereSql = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        const res = await db.query(`SELECT a.*, u.name AS actor_name, u.email AS actor_email
       FROM admin_audit_logs a
       JOIN users u ON u.id = a.actor_user_id
       ${whereSql}
       ORDER BY a.created_at DESC LIMIT $${idx}`, [...params, limit]);
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    // OPERATIONAL, FINANCE, TENANTS REPORTS (ADM-029, ADM-030, Section 21.1)
    app.get('/admin/reports/occupancy', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT rt.name AS room_type, r.floor,
              COUNT(*) AS total,
              COUNT(*) FILTER (WHERE r.status = 'AVAILABLE') AS available,
              COUNT(*) FILTER (WHERE r.status = 'RESERVED') AS reserved,
              COUNT(*) FILTER (WHERE r.status = 'OCCUPIED') AS occupied,
              COUNT(*) FILTER (WHERE r.status = 'MAINTENANCE') AS maintenance
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       WHERE r.archived_at IS NULL
       GROUP BY rt.name, r.floor
       ORDER BY r.floor ASC, rt.name ASC`);
        return sendSuccess(reply, request, res.rows);
    });
    app.get('/admin/reports/finance', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [`p.status = 'VERIFIED'`]; // PRD 21.2: Only VERIFIED counted as revenue!
        const params = [];
        let idx = 1;
        if (q.from_date) {
            conds.push(`p.verified_at >= $${idx++}::date`);
            params.push(q.from_date);
        }
        if (q.to_date) {
            conds.push(`p.verified_at < ($${idx++}::date + INTERVAL '1 day')`);
            params.push(q.to_date);
        }
        const summary = await db.query(`SELECT p.payment_type, COUNT(*) AS tx_count, COALESCE(SUM(p.amount), 0) AS total_amount
       FROM payments p WHERE ${conds.join(' AND ')}
       GROUP BY p.payment_type`, params);
        const overdue = await db.query(`SELECT COUNT(*) AS overdue_count, COALESCE(SUM(amount), 0) AS overdue_total
       FROM rent_invoices WHERE status = 'UNPAID' AND due_date < CURRENT_DATE`);
        const refunded = await db.query(`SELECT COUNT(*) AS refund_count, COALESCE(SUM(amount), 0) AS refund_total
       FROM refunds WHERE status = 'REFUNDED'`);
        return sendSuccess(reply, request, {
            verified_by_type: summary.rows.map((r) => ({
                payment_type: r.payment_type,
                tx_count: Number(r.tx_count),
                total_amount: Number(r.total_amount),
            })),
            overdue: {
                count: Number(overdue.rows[0].overdue_count),
                total_amount: Number(overdue.rows[0].overdue_total),
            },
            refunded: {
                count: Number(refunded.rows[0].refund_count),
                total_amount: Number(refunded.rows[0].refund_total),
            },
        });
    });
    app.get('/admin/reports/tenants', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT b.booking_code, u.name, u.email, u.phone, b.room_code_snapshot, b.checkin_date,
              b.planned_end_date, b.duration_months, b.status, b.monthly_price_snapshot
       FROM bookings b JOIN users u ON u.id = b.user_id
       WHERE b.status IN ('OCCUPIED', 'COMPLETED')
       ORDER BY b.checkin_date DESC`);
        return sendSuccess(reply, request, res.rows);
    });
    // EXPORTS: CSV / XLSX / PDF (ADM-031, Section 21.2, TC-24)
    app.post('/admin/exports', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            report_type: z.enum(['FINANCE', 'BOOKINGS', 'TENANTS', 'OVERDUE', 'OCCUPANCY']),
            format: z.enum(['CSV', 'XLSX', 'PDF']),
            status: z.string().optional(),
        })
            .parse(request.body);
        const db = getPool();
        let rows = [];
        let headers = [];
        if (body.report_type === 'FINANCE') {
            const res = await db.query(`SELECT p.id, b.booking_code, u.name AS penghuni, p.payment_type, p.amount, p.sender_name, p.verified_at
         FROM payments p
         JOIN bookings b ON b.id = p.booking_id
         JOIN users u ON u.id = p.user_id
         WHERE p.status = 'VERIFIED'
         ORDER BY p.verified_at DESC`);
            headers = ['ID', 'Kode Booking', 'Penghuni', 'Tipe', 'Nominal (IDR)', 'Pengirim', 'Waktu Verifikasi'];
            rows = res.rows.map((r) => ({
                ID: r.id,
                'Kode Booking': r.booking_code,
                Penghuni: r.penghuni,
                Tipe: r.payment_type,
                'Nominal (IDR)': Number(r.amount),
                Pengirim: r.sender_name,
                'Waktu Verifikasi': r.verified_at ? new Date(r.verified_at).toISOString() : '',
            }));
        }
        else if (body.report_type === 'BOOKINGS') {
            const params = [];
            const where = body.status ? 'WHERE b.status = $1' : '';
            if (body.status)
                params.push(body.status);
            const res = await db.query(`SELECT b.booking_code, u.name AS penghuni, b.room_code_snapshot, b.checkin_date, b.duration_months, b.status, b.monthly_price_snapshot
         FROM bookings b JOIN users u ON u.id = b.user_id ${where} ORDER BY b.created_at DESC`, params);
            headers = ['Kode Booking', 'Pemesan', 'Kamar', 'Tanggal Masuk', 'Durasi (Bln)', 'Status', 'Harga Bulanan'];
            rows = res.rows.map((r) => ({
                'Kode Booking': r.booking_code,
                Pemesan: r.penghuni,
                Kamar: r.room_code_snapshot,
                'Tanggal Masuk': String(r.checkin_date).slice(0, 10),
                'Durasi (Bln)': r.duration_months,
                Status: r.status,
                'Harga Bulanan': Number(r.monthly_price_snapshot),
            }));
        }
        else if (body.report_type === 'TENANTS') {
            const res = await db.query(`SELECT b.booking_code, u.name, u.phone, b.room_code_snapshot, b.checkin_date, b.planned_end_date, b.status
         FROM bookings b JOIN users u ON u.id = b.user_id WHERE b.status IN ('OCCUPIED','COMPLETED') ORDER BY b.checkin_date DESC`);
            headers = ['Kode Booking', 'Nama Penghuni', 'Telepon', 'Kamar', 'Masuk', 'Akhir Sewa', 'Status'];
            rows = res.rows.map((r) => ({
                'Kode Booking': r.booking_code,
                'Nama Penghuni': r.name,
                Telepon: r.phone ?? '-',
                Kamar: r.room_code_snapshot,
                Masuk: String(r.checkin_date).slice(0, 10),
                'Akhir Sewa': String(r.planned_end_date).slice(0, 10),
                Status: r.status,
            }));
        }
        else if (body.report_type === 'OVERDUE') {
            const res = await db.query(`SELECT ri.invoice_number, u.name, b.room_code_snapshot, ri.due_date, ri.amount
         FROM rent_invoices ri JOIN bookings b ON b.id = ri.booking_id JOIN users u ON u.id = b.user_id
         WHERE ri.status = 'UNPAID' AND ri.due_date < CURRENT_DATE ORDER BY ri.due_date ASC`);
            headers = ['No Invoice', 'Penghuni', 'Kamar', 'Jatuh Tempo', 'Nominal (IDR)'];
            rows = res.rows.map((r) => ({
                'No Invoice': r.invoice_number,
                Penghuni: r.name,
                Kamar: r.room_code_snapshot,
                'Jatuh Tempo': String(r.due_date).slice(0, 10),
                'Nominal (IDR)': Number(r.amount),
            }));
        }
        else {
            const res = await db.query(`SELECT r.room_code, rt.name AS tipe, r.floor, r.status, r.monthly_price
         FROM rooms r JOIN room_types rt ON rt.id = r.room_type_id WHERE r.archived_at IS NULL ORDER BY r.room_code`);
            headers = ['Kode Kamar', 'Tipe', 'Lantai', 'Status', 'Harga Bulanan'];
            rows = res.rows.map((r) => ({
                'Kode Kamar': r.room_code,
                Tipe: r.tipe,
                Lantai: r.floor,
                Status: r.status,
                'Harga Bulanan': Number(r.monthly_price),
            }));
        }
        const fileId = `${body.report_type.toLowerCase()}-${Date.now()}.${body.format.toLowerCase()}`;
        const relPath = path.posix.join('exports', fileId);
        const fullPath = path.join(env.storageDir, 'exports', fileId);
        await fs.mkdir(path.dirname(fullPath), { recursive: true });
        let mimeType = 'text/csv';
        if (body.format === 'CSV') {
            const escapeCsv = (v) => `"${String(v ?? '').replace(/"/g, '""')}"`;
            const lines = [headers.map(escapeCsv).join(',')];
            for (const r of rows) {
                lines.push(headers.map((h) => escapeCsv(r[h])).join(','));
            }
            await fs.writeFile(fullPath, lines.join('\n'), 'utf8');
            mimeType = 'text/csv; charset=utf-8';
        }
        else if (body.format === 'XLSX') {
            const wb = new ExcelJS.Workbook();
            const ws = wb.addWorksheet(body.report_type);
            ws.addRow(headers);
            for (const r of rows) {
                ws.addRow(headers.map((h) => r[h]));
            }
            await wb.xlsx.writeFile(fullPath);
            mimeType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
        }
        else {
            mimeType = 'application/pdf';
            await new Promise((resolve, reject) => {
                const doc = new PDFDocument({ margin: 40 });
                const chunks = [];
                doc.on('data', (c) => chunks.push(c));
                doc.on('end', async () => {
                    await fs.writeFile(fullPath, Buffer.concat(chunks));
                    resolve();
                });
                doc.on('error', reject);
                doc.fontSize(16).text(`Aurora Kost - Laporan ${body.report_type}`);
                doc.fontSize(10).text(`Dicetak: ${new Date().toLocaleString('id-ID', { timeZone: 'Asia/Jakarta' })} WIB`);
                doc.moveDown();
                if (rows.length === 0) {
                    doc.text('Tidak ada data untuk filter terpilih.');
                }
                else {
                    for (const r of rows) {
                        doc.fontSize(9).text(headers.map((h) => `${h}: ${r[h]}`).join(' | '));
                        doc.moveDown(0.3);
                    }
                }
                doc.end();
            });
        }
        const stat = await fs.stat(fullPath);
        const ins = await db.query(`INSERT INTO export_jobs (requested_by, report_type, format, filters, file_path, mime_type, file_size, expires_at)
       VALUES ($1, $2, $3, $4::jsonb, $5, $6, $7, NOW() + INTERVAL '24 hours')
       RETURNING id, expires_at`, [request.authUser.id, body.report_type, body.format, JSON.stringify(body), relPath, mimeType, stat.size]);
        await recordAdminAudit({
            actorUserId: request.authUser.id,
            action: 'REPORT_EXPORTED',
            resourceType: 'EXPORT',
            resourceId: Number(ins.rows[0].id),
            newValue: { report_type: body.report_type, format: body.format, row_count: rows.length },
            requestId: request.id,
            ipAddress: request.ip,
        });
        return sendSuccess(reply, request, {
            export_id: Number(ins.rows[0].id),
            report_type: body.report_type,
            format: body.format,
            row_count: rows.length,
            download_endpoint: `/api/v1/admin/exports/${ins.rows[0].id}`,
            expires_at: ins.rows[0].expires_at,
        }, 201);
    });
    app.get('/admin/exports/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const res = await db.query('SELECT * FROM export_jobs WHERE id = $1', [Number(id)]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'EXPORT_NOT_FOUND', 'File ekspor tidak ditemukan.');
        }
        const job = res.rows[0];
        if (new Date(job.expires_at) <= new Date()) {
            throw new AppError(410, 'EXPORT_EXPIRED', 'Tautan unduh ekspor telah kedaluwarsa.');
        }
        const fullPath = resolveStoredFilePath(job.file_path);
        const data = await fs.readFile(fullPath).catch(() => null);
        if (!data) {
            throw new AppError(404, 'FILE_NOT_FOUND', 'File ekspor tidak tersedia di penyimpanan.');
        }
        reply.header('Content-Type', job.mime_type);
        reply.header('Content-Disposition', `attachment; filename="aurora-kost-${job.report_type.toLowerCase()}-${job.id}.${job.format.toLowerCase()}"`);
        return reply.send(data);
    });
    // SCHEDULER MONITORING & MANUAL TRIGGER (Section 20.3)
    app.get('/admin/scheduler/runs', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM scheduler_runs ORDER BY started_at DESC LIMIT 30');
        return sendSuccess(reply, request, res.rows);
    });
    app.post('/admin/scheduler/trigger', { preHandler: [requireAdmin] }, async (request, reply) => {
        const results = await runAllScheduledJobs();
        return sendSuccess(reply, request, results);
    });
}
//# sourceMappingURL=admin.management.routes.js.map