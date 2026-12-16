import { z } from 'zod';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireAdmin } from '../../middleware/auth.js';
import { recordAdminAudit } from '../../services/audit.js';
import { deleteStoredFile, saveUploadedImage } from '../../utils/fileSecurity.js';
import { AppError, sendSuccess } from '../../utils/response.js';
export async function adminRoomsRoutes(app) {
    // GET /admin/rooms
    app.get('/admin/rooms', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conds = [];
        const params = [];
        let idx = 1;
        if (q.include_archived !== 'true') {
            conds.push('r.archived_at IS NULL');
        }
        if (q.status) {
            conds.push(`r.status = $${idx}`);
            params.push(q.status);
            idx++;
        }
        if (q.search && q.search.trim()) {
            conds.push(`(LOWER(r.room_code) LIKE $${idx} OR LOWER(r.title) LIKE $${idx})`);
            params.push(`%${q.search.trim().toLowerCase()}%`);
            idx++;
        }
        const whereSql = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        const res = await db.query(`SELECT r.*, rt.name AS room_type_name,
              (SELECT ri.file_path FROM room_images ri WHERE ri.room_id = r.id ORDER BY ri.is_cover DESC, ri.sort_order ASC LIMIT 1) AS cover_image_path
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       ${whereSql}
       ORDER BY r.archived_at NULLS FIRST, r.room_code ASC`, params);
        return sendSuccess(reply, request, res.rows.map((r) => ({
            ...r,
            id: Number(r.id),
            property_id: Number(r.property_id),
            room_type_id: Number(r.room_type_id),
            size_m2: Number(r.size_m2),
            monthly_price: Number(r.monthly_price),
            booking_fee: Number(r.booking_fee),
            cover_image_url: r.cover_image_path ? `/storage/${r.cover_image_path}` : null,
        })));
    });
    // POST /admin/rooms
    app.post('/admin/rooms', { preHandler: [requireAdmin] }, async (request, reply) => {
        const schema = z.object({
            room_type_id: z.number().int().positive(),
            room_code: z.string().trim().min(1).max(40),
            title: z.string().trim().min(2).max(150),
            floor: z.number().int().min(1).max(50).default(1),
            size_m2: z.number().positive(),
            size_label: z.string().trim().max(60).nullable().optional(),
            max_occupancy: z.number().int().min(1).max(10).default(1),
            monthly_price: z.number().positive(),
            booking_fee: z.number().min(0).default(0),
            booking_fee_deadline_hours_override: z.number().int().min(1).nullable().optional(),
            first_rent_deadline_days_override: z.number().int().min(1).nullable().optional(),
            payment_due_day_override: z.number().int().min(1).max(31).nullable().optional(),
            description: z.string().default(''),
            house_rules: z.string().default(''),
            status: z.enum(['AVAILABLE', 'MAINTENANCE']).default('AVAILABLE'),
            is_featured: z.boolean().default(false),
            featured_order: z.number().int().default(0),
            is_published: z.boolean().default(true),
            amenity_ids: z.array(z.number().int().positive()).default([]),
        });
        const body = schema.parse(request.body);
        const created = await withTransaction(async (client) => {
            const propRes = await client.query('SELECT id FROM properties LIMIT 1');
            const propertyId = propRes.rows[0].id;
            const dup = await client.query('SELECT id FROM rooms WHERE property_id = $1 AND LOWER(room_code) = $2', [propertyId, body.room_code.toLowerCase()]);
            if (dup.rows.length > 0) {
                throw new AppError(409, 'ROOM_CODE_EXISTS', 'Nomor/kode kamar sudah digunakan.');
            }
            if (body.is_featured && (!body.is_published || body.status === 'MAINTENANCE')) {
                throw new AppError(422, 'FEATURED_ROOM_NOT_PUBLISHABLE', 'Kamar unggulan harus dipublikasikan dan tidak berstatus MAINTENANCE.');
            }
            const isAvail = body.status === 'AVAILABLE';
            const ins = await client.query(`INSERT INTO rooms (
          property_id, room_type_id, room_code, title, floor, size_m2, size_label, max_occupancy,
          monthly_price, booking_fee, booking_fee_deadline_hours_override,
          first_rent_deadline_days_override, payment_due_day_override,
          description, house_rules, status, is_featured, featured_order, is_published, available_since
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19, CASE WHEN $20 THEN NOW() ELSE NULL END)
        RETURNING *`, [
                propertyId,
                body.room_type_id,
                body.room_code,
                body.title,
                body.floor,
                body.size_m2,
                body.size_label ?? null,
                body.max_occupancy,
                body.monthly_price,
                body.booking_fee,
                body.booking_fee_deadline_hours_override ?? null,
                body.first_rent_deadline_days_override ?? null,
                body.payment_due_day_override ?? null,
                body.description,
                body.house_rules,
                body.status,
                body.is_featured,
                body.featured_order,
                body.is_published,
                isAvail,
            ]);
            const room = ins.rows[0];
            for (const amenityId of body.amenity_ids) {
                await client.query('INSERT INTO room_amenities (room_id, amenity_id) VALUES ($1, $2) ON CONFLICT DO NOTHING', [room.id, amenityId]);
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'ROOM_CREATED',
                resourceType: 'ROOM',
                resourceId: Number(room.id),
                newValue: body,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            return room;
        });
        return sendSuccess(reply, request, {
            ...created,
            id: Number(created.id),
            monthly_price: Number(created.monthly_price),
            booking_fee: Number(created.booking_fee),
        }, 201);
    });
    // GET /admin/rooms/:id
    app.get('/admin/rooms/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const res = await db.query(`SELECT r.*, rt.name AS room_type_name
       FROM rooms r JOIN room_types rt ON rt.id = r.room_type_id WHERE r.id = $1`, [Number(id)]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'ROOM_NOT_FOUND', 'Kamar tidak ditemukan.');
        }
        const r = res.rows[0];
        const images = await db.query('SELECT * FROM room_images WHERE room_id = $1 ORDER BY is_cover DESC, sort_order ASC, id ASC', [Number(id)]);
        const amenities = await db.query(`SELECT a.* FROM room_amenities ra JOIN amenities a ON a.id = ra.amenity_id WHERE ra.room_id = $1`, [Number(id)]);
        return sendSuccess(reply, request, {
            ...r,
            id: Number(r.id),
            room_type_id: Number(r.room_type_id),
            size_m2: Number(r.size_m2),
            monthly_price: Number(r.monthly_price),
            booking_fee: Number(r.booking_fee),
            images: images.rows.map((i) => ({ ...i, id: Number(i.id), url: `/storage/${i.file_path}` })),
            amenities: amenities.rows.map((a) => ({ ...a, id: Number(a.id) })),
        });
    });
    // PATCH /admin/rooms/:id (enforces ADM-007 status lock, ADM-027 price history)
    app.patch('/admin/rooms/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const roomId = Number(id);
        const schema = z.object({
            room_type_id: z.number().int().positive().optional(),
            room_code: z.string().trim().min(1).max(40).optional(),
            title: z.string().trim().min(2).max(150).optional(),
            floor: z.number().int().min(1).max(50).optional(),
            size_m2: z.number().positive().optional(),
            size_label: z.string().trim().max(60).nullable().optional(),
            max_occupancy: z.number().int().min(1).max(10).optional(),
            monthly_price: z.number().positive().optional(),
            booking_fee: z.number().min(0).optional(),
            price_change_reason: z.string().max(300).optional(),
            booking_fee_deadline_hours_override: z.number().int().min(1).nullable().optional(),
            first_rent_deadline_days_override: z.number().int().min(1).nullable().optional(),
            payment_due_day_override: z.number().int().min(1).max(31).nullable().optional(),
            description: z.string().optional(),
            house_rules: z.string().optional(),
            status: z.enum(['AVAILABLE', 'MAINTENANCE']).optional(),
            is_featured: z.boolean().optional(),
            featured_order: z.number().int().optional(),
            is_published: z.boolean().optional(),
            archived: z.boolean().optional(),
            amenity_ids: z.array(z.number().int().positive()).optional(),
        });
        const body = schema.parse(request.body);
        const updated = await withTransaction(async (client) => {
            const currRes = await client.query('SELECT * FROM rooms WHERE id = $1 FOR UPDATE', [roomId]);
            if (currRes.rows.length === 0) {
                throw new AppError(404, 'ROOM_NOT_FOUND', 'Kamar tidak ditemukan.');
            }
            const curr = currRes.rows[0];
            // ADM-007: Cannot force RESERVED/OCCUPIED room to AVAILABLE or MAINTENANCE while active booking exists
            if (body.status && body.status !== curr.status) {
                const activeBooking = await client.query(`SELECT id, status FROM bookings
           WHERE room_id = $1 AND status IN ('WAITING_BOOKING_FEE','WAITING_FIRST_MONTH_RENT','READY_TO_CHECK_IN','OCCUPIED')`, [roomId]);
                if (activeBooking.rows.length > 0) {
                    throw new AppError(409, 'ROOM_HAS_ACTIVE_BOOKING', 'Status kamar RESERVED/OCCUPIED tidak boleh diubah manual sebelum booking/penghunian diselesaikan.');
                }
            }
            const nextStatus = body.status ?? curr.status;
            const nextPublished = body.is_published ?? curr.is_published;
            const nextFeatured = body.is_featured ?? curr.is_featured;
            if (nextFeatured && (!nextPublished || nextStatus === 'MAINTENANCE' || body.archived)) {
                throw new AppError(422, 'FEATURED_ROOM_NOT_PUBLISHABLE', 'Kamar yang diarsipkan, tidak terbit, atau MAINTENANCE tidak boleh menjadi kamar unggulan.');
            }
            const nextPrice = body.monthly_price ?? Number(curr.monthly_price);
            const nextFee = body.booking_fee ?? Number(curr.booking_fee);
            if (nextPrice !== Number(curr.monthly_price) || nextFee !== Number(curr.booking_fee)) {
                await client.query(`INSERT INTO room_price_histories (
            room_id, old_monthly_price, new_monthly_price, old_booking_fee, new_booking_fee, changed_by, reason
          ) VALUES ($1, $2, $3, $4, $5, $6, $7)`, [
                    roomId,
                    curr.monthly_price,
                    nextPrice,
                    curr.booking_fee,
                    nextFee,
                    request.authUser.id,
                    body.price_change_reason ?? 'Pembaruan tarif kamar oleh Admin',
                ]);
            }
            const archivedAt = body.archived === true ? new Date() : body.archived === false ? null : curr.archived_at;
            const availableSince = body.status === 'AVAILABLE' && curr.status !== 'AVAILABLE'
                ? new Date()
                : curr.available_since;
            const updRes = await client.query(`UPDATE rooms
         SET room_type_id = $1,
             room_code = $2,
             title = $3,
             floor = $4,
             size_m2 = $5,
             size_label = $6,
             max_occupancy = $7,
             monthly_price = $8,
             booking_fee = $9,
             booking_fee_deadline_hours_override = $10,
             first_rent_deadline_days_override = $11,
             payment_due_day_override = $12,
             description = $13,
             house_rules = $14,
             status = $15,
             is_featured = $16,
             featured_order = $17,
             is_published = $18,
             archived_at = $19,
             available_since = $20,
             updated_at = NOW()
         WHERE id = $21
         RETURNING *`, [
                body.room_type_id ?? curr.room_type_id,
                body.room_code ?? curr.room_code,
                body.title ?? curr.title,
                body.floor ?? curr.floor,
                body.size_m2 ?? curr.size_m2,
                body.size_label !== undefined ? body.size_label : curr.size_label,
                body.max_occupancy ?? curr.max_occupancy,
                nextPrice,
                nextFee,
                body.booking_fee_deadline_hours_override !== undefined
                    ? body.booking_fee_deadline_hours_override
                    : curr.booking_fee_deadline_hours_override,
                body.first_rent_deadline_days_override !== undefined
                    ? body.first_rent_deadline_days_override
                    : curr.first_rent_deadline_days_override,
                body.payment_due_day_override !== undefined
                    ? body.payment_due_day_override
                    : curr.payment_due_day_override,
                body.description ?? curr.description,
                body.house_rules ?? curr.house_rules,
                nextStatus,
                nextFeatured,
                body.featured_order ?? curr.featured_order,
                nextPublished,
                archivedAt,
                availableSince,
                roomId,
            ]);
            if (body.amenity_ids) {
                await client.query('DELETE FROM room_amenities WHERE room_id = $1', [roomId]);
                for (const amenityId of body.amenity_ids) {
                    await client.query('INSERT INTO room_amenities (room_id, amenity_id) VALUES ($1, $2) ON CONFLICT DO NOTHING', [roomId, amenityId]);
                }
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'ROOM_UPDATED',
                resourceType: 'ROOM',
                resourceId: roomId,
                oldValue: {
                    monthly_price: Number(curr.monthly_price),
                    booking_fee: Number(curr.booking_fee),
                    status: curr.status,
                    is_published: curr.is_published,
                },
                newValue: body,
                reason: body.price_change_reason ?? null,
                requestId: request.id,
                ipAddress: request.ip,
            }, client);
            return updRes.rows[0];
        });
        return sendSuccess(reply, request, {
            ...updated,
            id: Number(updated.id),
            monthly_price: Number(updated.monthly_price),
            booking_fee: Number(updated.booking_fee),
        });
    });
    // DELETE /admin/rooms/:id (ADM-002: Delete only if no bookings/reports history; otherwise archive!)
    app.delete('/admin/rooms/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const roomId = Number(id);
        const outcome = await withTransaction(async (client) => {
            const currRes = await client.query('SELECT * FROM rooms WHERE id = $1 FOR UPDATE', [roomId]);
            if (currRes.rows.length === 0) {
                throw new AppError(404, 'ROOM_NOT_FOUND', 'Kamar tidak ditemukan.');
            }
            const hasBookings = await client.query('SELECT id FROM bookings WHERE room_id = $1 LIMIT 1', [
                roomId,
            ]);
            const hasReports = await client.query('SELECT id FROM reports WHERE room_id = $1 LIMIT 1', [
                roomId,
            ]);
            if (hasBookings.rows.length > 0 || hasReports.rows.length > 0) {
                // Check active booking before archiving
                const active = await client.query(`SELECT id FROM bookings WHERE room_id = $1 AND status IN ('WAITING_BOOKING_FEE','WAITING_FIRST_MONTH_RENT','READY_TO_CHECK_IN','OCCUPIED')`, [roomId]);
                if (active.rows.length > 0) {
                    throw new AppError(409, 'ROOM_HAS_ACTIVE_BOOKING', 'Kamar yang memiliki booking atau penghuni aktif tidak dapat diarsipkan.');
                }
                await client.query(`UPDATE rooms SET archived_at = NOW(), is_published = FALSE, is_featured = FALSE, updated_at = NOW() WHERE id = $1`, [roomId]);
                await recordAdminAudit({
                    actorUserId: request.authUser.id,
                    action: 'ROOM_ARCHIVED',
                    resourceType: 'ROOM',
                    resourceId: roomId,
                    reason: 'Memiliki histori booking/laporan sehingga diarsipkan.',
                    requestId: request.id,
                }, client);
                return { action: 'ARCHIVED' };
            }
            const imgs = await client.query('SELECT file_path FROM room_images WHERE room_id = $1', [roomId]);
            await client.query('DELETE FROM rooms WHERE id = $1', [roomId]);
            for (const img of imgs.rows) {
                await deleteStoredFile(img.file_path);
            }
            await recordAdminAudit({
                actorUserId: request.authUser.id,
                action: 'ROOM_DELETED',
                resourceType: 'ROOM',
                resourceId: roomId,
                requestId: request.id,
            }, client);
            return { action: 'DELETED' };
        });
        return sendSuccess(reply, request, outcome);
    });
    // POST /admin/rooms/:id/images
    app.post('/admin/rooms/:id/images', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const roomId = Number(id);
        const parts = request.parts();
        let fileBuffer = null;
        let altText = null;
        let isCover = false;
        for await (const part of parts) {
            if (part.type === 'file') {
                fileBuffer = await part.toBuffer();
            }
            else {
                if (part.fieldname === 'alt_text')
                    altText = String(part.value ?? '').trim() || null;
                if (part.fieldname === 'is_cover')
                    isCover = String(part.value) === 'true';
            }
        }
        if (!fileBuffer) {
            throw new AppError(422, 'FILE_REQUIRED', 'Foto kamar wajib dipilih.');
        }
        const db = getPool();
        const propRes = await db.query('SELECT max_room_photos FROM properties LIMIT 1');
        const maxPhotos = propRes.rows[0]?.max_room_photos ?? 10;
        const countRes = await db.query('SELECT COUNT(*) AS cnt FROM room_images WHERE room_id = $1', [roomId]);
        const currentCount = Number(countRes.rows[0]?.cnt ?? 0);
        if (currentCount >= maxPhotos) {
            throw new AppError(422, 'MAX_ROOM_PHOTOS_REACHED', `Maksimal ${maxPhotos} foto per kamar.`);
        }
        const saved = await saveUploadedImage(fileBuffer, 'public', 'rooms');
        const created = await withTransaction(async (client) => {
            const shouldCover = isCover || currentCount === 0;
            if (shouldCover) {
                await client.query('UPDATE room_images SET is_cover = FALSE WHERE room_id = $1', [roomId]);
            }
            const ins = await client.query(`INSERT INTO room_images (room_id, file_path, mime_type, file_size, alt_text, is_cover, sort_order)
         VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING *`, [
                roomId,
                saved.relativePath,
                saved.validated.mimeType,
                saved.validated.size,
                altText,
                shouldCover,
                currentCount,
            ]);
            return ins.rows[0];
        });
        return sendSuccess(reply, request, {
            ...created,
            id: Number(created.id),
            url: `/storage/${created.file_path}`,
        }, 201);
    });
    // PATCH /admin/rooms/:id/images/:image_id (set cover / reorder)
    app.patch('/admin/rooms/:id/images/:image_id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id, image_id } = request.params;
        const body = z
            .object({
            is_cover: z.boolean().optional(),
            sort_order: z.number().int().min(0).optional(),
            alt_text: z.string().max(200).optional(),
        })
            .parse(request.body);
        const updated = await withTransaction(async (client) => {
            if (body.is_cover === true) {
                await client.query('UPDATE room_images SET is_cover = FALSE WHERE room_id = $1', [
                    Number(id),
                ]);
            }
            const res = await client.query(`UPDATE room_images
           SET is_cover = COALESCE($1, is_cover),
               sort_order = COALESCE($2, sort_order),
               alt_text = COALESCE($3, alt_text)
           WHERE id = $4 AND room_id = $5 RETURNING *`, [body.is_cover ?? null, body.sort_order ?? null, body.alt_text ?? null, Number(image_id), Number(id)]);
            if (res.rows.length === 0) {
                throw new AppError(404, 'IMAGE_NOT_FOUND', 'Foto kamar tidak ditemukan.');
            }
            return res.rows[0];
        });
        return sendSuccess(reply, request, {
            ...updated,
            id: Number(updated.id),
            url: `/storage/${updated.file_path}`,
        });
    });
    // DELETE /admin/rooms/:id/images/:image_id (PRD 19.7: auto-assign replacement cover if cover deleted)
    app.delete('/admin/rooms/:id/images/:image_id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id, image_id } = request.params;
        const roomId = Number(id);
        const imageId = Number(image_id);
        await withTransaction(async (client) => {
            const delRes = await client.query('DELETE FROM room_images WHERE id = $1 AND room_id = $2 RETURNING file_path, is_cover', [imageId, roomId]);
            if (delRes.rows.length === 0) {
                throw new AppError(404, 'IMAGE_NOT_FOUND', 'Foto kamar tidak ditemukan.');
            }
            await deleteStoredFile(delRes.rows[0].file_path);
            if (delRes.rows[0].is_cover) {
                await client.query(`UPDATE room_images SET is_cover = TRUE
             WHERE id = (SELECT id FROM room_images WHERE room_id = $1 ORDER BY sort_order ASC, id ASC LIMIT 1)`, [roomId]);
            }
        });
        return sendSuccess(reply, request, { deleted: true });
    });
    // GET / POST / PATCH /admin/room-types (ADM-004)
    app.get('/admin/room-types', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM room_types ORDER BY sort_order ASC, id ASC');
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    app.post('/admin/room-types', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            name: z.string().trim().min(2).max(120),
            description: z.string().optional().default(''),
            sort_order: z.number().int().optional().default(0),
        })
            .parse(request.body);
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const ins = await db.query(`INSERT INTO room_types (property_id, name, description, sort_order)
       VALUES ($1, $2, $3, $4) RETURNING *`, [propRes.rows[0].id, body.name, body.description, body.sort_order]);
        return sendSuccess(reply, request, { ...ins.rows[0], id: Number(ins.rows[0].id) }, 201);
    });
    app.patch('/admin/room-types/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            name: z.string().trim().min(2).max(120).optional(),
            description: z.string().optional(),
            is_active: z.boolean().optional(),
            sort_order: z.number().int().optional(),
        })
            .parse(request.body);
        const db = getPool();
        const upd = await db.query(`UPDATE room_types
       SET name = COALESCE($1, name),
           description = COALESCE($2, description),
           is_active = COALESCE($3, is_active),
           sort_order = COALESCE($4, sort_order),
           updated_at = NOW()
       WHERE id = $5 RETURNING *`, [body.name ?? null, body.description ?? null, body.is_active ?? null, body.sort_order ?? null, Number(id)]);
        if (upd.rows.length === 0) {
            throw new AppError(404, 'ROOM_TYPE_NOT_FOUND', 'Tipe kamar tidak ditemukan.');
        }
        return sendSuccess(reply, request, { ...upd.rows[0], id: Number(upd.rows[0].id) });
    });
    // GET / POST / PATCH / DELETE /admin/amenities (ADM-005)
    app.get('/admin/amenities', { preHandler: [requireAdmin] }, async (request, reply) => {
        const db = getPool();
        const res = await db.query('SELECT * FROM amenities ORDER BY category ASC, name ASC');
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    app.post('/admin/amenities', { preHandler: [requireAdmin] }, async (request, reply) => {
        const body = z
            .object({
            name: z.string().trim().min(2).max(100),
            category: z.string().trim().min(2).max(60).default('UMUM'),
            icon_key: z.string().trim().min(2).max(60).default('check_circle'),
        })
            .parse(request.body);
        const db = getPool();
        const propRes = await db.query('SELECT id FROM properties LIMIT 1');
        const ins = await db.query(`INSERT INTO amenities (property_id, name, category, icon_key) VALUES ($1, $2, $3, $4) RETURNING *`, [propRes.rows[0].id, body.name, body.category, body.icon_key]);
        return sendSuccess(reply, request, { ...ins.rows[0], id: Number(ins.rows[0].id) }, 201);
    });
    app.patch('/admin/amenities/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const body = z
            .object({
            name: z.string().trim().min(2).max(100).optional(),
            category: z.string().trim().min(2).max(60).optional(),
            icon_key: z.string().trim().min(2).max(60).optional(),
            is_active: z.boolean().optional(),
        })
            .parse(request.body);
        const db = getPool();
        const upd = await db.query(`UPDATE amenities
       SET name = COALESCE($1, name),
           category = COALESCE($2, category),
           icon_key = COALESCE($3, icon_key),
           is_active = COALESCE($4, is_active),
           updated_at = NOW()
       WHERE id = $5 RETURNING *`, [body.name ?? null, body.category ?? null, body.icon_key ?? null, body.is_active ?? null, Number(id)]);
        if (upd.rows.length === 0) {
            throw new AppError(404, 'AMENITY_NOT_FOUND', 'Fasilitas tidak ditemukan.');
        }
        return sendSuccess(reply, request, { ...upd.rows[0], id: Number(upd.rows[0].id) });
    });
    app.delete('/admin/amenities/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const upd = await db.query('UPDATE amenities SET is_active = FALSE, updated_at = NOW() WHERE id = $1 RETURNING id', [Number(id)]);
        if (upd.rows.length === 0) {
            throw new AppError(404, 'AMENITY_NOT_FOUND', 'Fasilitas tidak ditemukan.');
        }
        return sendSuccess(reply, request, { archived: true });
    });
    // GET /admin/room-price-histories (ADM-027)
    app.get('/admin/room-price-histories', { preHandler: [requireAdmin] }, async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const params = [];
        const where = q.room_id ? 'WHERE h.room_id = $1' : '';
        if (q.room_id)
            params.push(Number(q.room_id));
        const res = await db.query(`SELECT h.*, r.room_code, r.title AS room_title, u.name AS changed_by_name
       FROM room_price_histories h
       JOIN rooms r ON r.id = h.room_id
       JOIN users u ON u.id = h.changed_by
       ${where}
       ORDER BY h.created_at DESC LIMIT 100`, params);
        return sendSuccess(reply, request, res.rows.map((row) => ({
            ...row,
            id: Number(row.id),
            room_id: Number(row.room_id),
            old_monthly_price: Number(row.old_monthly_price),
            new_monthly_price: Number(row.new_monthly_price),
            old_booking_fee: Number(row.old_booking_fee),
            new_booking_fee: Number(row.new_booking_fee),
        })));
    });
}
//# sourceMappingURL=admin.rooms.routes.js.map