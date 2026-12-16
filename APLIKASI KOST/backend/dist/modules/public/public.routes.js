import { getPool } from '../../db/pool.js';
import { optionalAuth } from '../../middleware/auth.js';
import { AppError, sendSuccess } from '../../utils/response.js';
export async function publicRoutes(app) {
    // GET /public/property
    app.get('/public/property', async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT id, name, tagline, address, city, province, postal_code, latitude, longitude,
              location_notes, phone, whatsapp, email, description, timezone,
              default_booking_fee, booking_fee_deadline_hours, first_rent_deadline_days,
              rejection_grace_hours, min_duration_months, max_duration_months, monthly_due_day,
              late_fee_enabled, late_fee_description, checkin_time, checkout_time,
              general_rules, booking_policy, cancellation_policy, refund_policy,
              terms_of_service, privacy_policy, policy_version, faq_items
       FROM properties WHERE is_active = TRUE ORDER BY id ASC LIMIT 1`);
        if (res.rows.length === 0) {
            throw new AppError(404, 'PROPERTY_NOT_FOUND', 'Profil properti belum dikonfigurasi.');
        }
        const p = res.rows[0];
        return sendSuccess(reply, request, {
            ...p,
            id: Number(p.id),
            default_booking_fee: Number(p.default_booking_fee),
            latitude: p.latitude ? Number(p.latitude) : null,
            longitude: p.longitude ? Number(p.longitude) : null,
        });
    });
    // GET /public/property/hours
    app.get('/public/property/hours', async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT weekday, open_time, close_time, is_closed, note
       FROM property_operating_hours
       ORDER BY weekday ASC`);
        return sendSuccess(reply, request, res.rows);
    });
    // GET /public/amenities
    app.get('/public/amenities', async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT id, name, category, icon_key
       FROM amenities WHERE is_active = TRUE
       ORDER BY category ASC, name ASC`);
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    // GET /public/room-types
    app.get('/public/room-types', async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT id, name, description, sort_order
       FROM room_types WHERE is_active = TRUE
       ORDER BY sort_order ASC, id ASC`);
        return sendSuccess(reply, request, res.rows.map((r) => ({ ...r, id: Number(r.id) })));
    });
    // GET /public/rooms (search, min_price, max_price, room_type_id, amenity_ids, status, featured, newly_available, sort, limit, offset)
    app.get('/public/rooms', async (request, reply) => {
        const q = request.query;
        const db = getPool();
        const conditions = ['r.archived_at IS NULL', 'r.is_published = TRUE'];
        const params = [];
        let idx = 1;
        if (q.search && q.search.trim()) {
            conditions.push(`(LOWER(r.room_code) LIKE $${idx} OR LOWER(r.title) LIKE $${idx} OR LOWER(rt.name) LIKE $${idx} OR LOWER(r.description) LIKE $${idx})`);
            params.push(`%${q.search.trim().toLowerCase()}%`);
            idx++;
        }
        if (q.min_price && !Number.isNaN(Number(q.min_price))) {
            conditions.push(`r.monthly_price >= $${idx}`);
            params.push(Number(q.min_price));
            idx++;
        }
        if (q.max_price && !Number.isNaN(Number(q.max_price))) {
            conditions.push(`r.monthly_price <= $${idx}`);
            params.push(Number(q.max_price));
            idx++;
        }
        if (q.room_type_id && !Number.isNaN(Number(q.room_type_id))) {
            conditions.push(`r.room_type_id = $${idx}`);
            params.push(Number(q.room_type_id));
            idx++;
        }
        if (q.status && ['AVAILABLE', 'RESERVED', 'OCCUPIED', 'MAINTENANCE'].includes(q.status)) {
            conditions.push(`r.status = $${idx}`);
            params.push(q.status);
            idx++;
        }
        if (q.featured === 'true') {
            conditions.push('r.is_featured = TRUE');
        }
        if (q.newly_available === 'true') {
            conditions.push(`r.status = 'AVAILABLE' AND r.available_since IS NOT NULL`);
        }
        if (q.amenity_ids && q.amenity_ids.trim()) {
            const ids = q.amenity_ids
                .split(',')
                .map((v) => Number(v.trim()))
                .filter((v) => Number.isInteger(v) && v > 0);
            if (ids.length > 0) {
                // Every requested amenity must belong to the room (AND filter)
                conditions.push(`(SELECT COUNT(DISTINCT ra2.amenity_id) FROM room_amenities ra2 WHERE ra2.room_id = r.id AND ra2.amenity_id = ANY($${idx}::bigint[])) = ${ids.length}`);
                params.push(ids);
                idx++;
            }
        }
        let orderBy = 'r.is_featured DESC, r.featured_order ASC, r.room_code ASC';
        if (q.sort === 'price_asc')
            orderBy = 'r.monthly_price ASC, r.room_code ASC';
        else if (q.sort === 'price_desc')
            orderBy = 'r.monthly_price DESC, r.room_code ASC';
        else if (q.sort === 'newest_available')
            orderBy = `CASE WHEN r.status = 'AVAILABLE' THEN 0 ELSE 1 END ASC, r.available_since DESC NULLS LAST, r.id DESC`;
        else if (q.sort === 'featured')
            orderBy = 'r.is_featured DESC, r.featured_order ASC, r.monthly_price ASC';
        const limit = Math.min(Math.max(Number(q.limit ?? 20), 1), 100);
        const offset = Math.max(Number(q.offset ?? 0), 0);
        const whereSql = conditions.join(' AND ');
        const countRes = await db.query(`SELECT COUNT(*) AS total
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       WHERE ${whereSql}`, params);
        const total = Number(countRes.rows[0]?.total ?? 0);
        const roomsRes = await db.query(`SELECT r.id, r.room_code, r.title, r.floor, r.size_m2, r.size_label, r.max_occupancy,
              r.monthly_price, r.booking_fee, r.status, r.is_featured, r.available_since,
              rt.id AS room_type_id, rt.name AS room_type_name,
              (SELECT ri.file_path FROM room_images ri WHERE ri.room_id = r.id ORDER BY ri.is_cover DESC, ri.sort_order ASC, ri.id ASC LIMIT 1) AS cover_image_path
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       WHERE ${whereSql}
       ORDER BY ${orderBy}
       LIMIT $${idx} OFFSET $${idx + 1}`, [...params, limit, offset]);
        const roomIds = roomsRes.rows.map((r) => Number(r.id));
        const amenitiesByRoom = {};
        if (roomIds.length > 0) {
            const amRes = await db.query(`SELECT ra.room_id, a.id, a.name, a.category, a.icon_key
         FROM room_amenities ra
         JOIN amenities a ON a.id = ra.amenity_id
         WHERE ra.room_id = ANY($1::bigint[]) AND a.is_active = TRUE
         ORDER BY a.name ASC`, [roomIds]);
            for (const row of amRes.rows) {
                const rid = Number(row.room_id);
                if (!amenitiesByRoom[rid])
                    amenitiesByRoom[rid] = [];
                amenitiesByRoom[rid].push({
                    id: Number(row.id),
                    name: row.name,
                    category: row.category,
                    icon_key: row.icon_key,
                });
            }
        }
        const items = roomsRes.rows.map((r) => ({
            id: Number(r.id),
            room_code: r.room_code,
            title: r.title,
            room_type_id: Number(r.room_type_id),
            room_type_name: r.room_type_name,
            floor: r.floor,
            size_m2: Number(r.size_m2),
            size_label: r.size_label || null,
            max_occupancy: r.max_occupancy,
            monthly_price: Number(r.monthly_price),
            booking_fee: Number(r.booking_fee),
            status: r.status,
            is_featured: r.is_featured,
            available_since: r.available_since,
            cover_image_url: r.cover_image_path ? `/storage/${r.cover_image_path}` : null,
            amenities: amenitiesByRoom[Number(r.id)] ?? [],
        }));
        return sendSuccess(reply, request, items, 200, { total, limit, offset });
    });
    // GET /public/rooms/:room_id (never leaks tenant/booking info! ACC-GUE-01)
    app.get('/public/rooms/:room_id', async (request, reply) => {
        const { room_id } = request.params;
        const roomId = Number(room_id);
        if (!Number.isInteger(roomId) || roomId <= 0) {
            throw new AppError(400, 'INVALID_ROOM_ID', 'ID kamar tidak valid.');
        }
        const db = getPool();
        const roomRes = await db.query(`SELECT r.id, r.room_code, r.title, r.floor, r.size_m2, r.size_label, r.max_occupancy,
              r.monthly_price, r.booking_fee, r.description, r.house_rules,
              r.status, r.is_featured, r.available_since,
              r.booking_fee_deadline_hours_override, r.first_rent_deadline_days_override, r.payment_due_day_override,
              rt.id AS room_type_id, rt.name AS room_type_name, rt.description AS room_type_description,
              p.booking_fee_deadline_hours, p.first_rent_deadline_days, p.rejection_grace_hours,
              p.monthly_due_day, p.min_duration_months, p.max_duration_months,
              p.booking_policy, p.cancellation_policy, p.refund_policy, p.policy_version
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       JOIN properties p ON p.id = r.property_id
       WHERE r.id = $1 AND r.archived_at IS NULL AND r.is_published = TRUE`, [roomId]);
        if (roomRes.rows.length === 0) {
            throw new AppError(404, 'ROOM_NOT_FOUND', 'Kamar tidak ditemukan.');
        }
        const r = roomRes.rows[0];
        const imagesRes = await db.query(`SELECT id, file_path, alt_text, is_cover, sort_order
       FROM room_images WHERE room_id = $1
       ORDER BY is_cover DESC, sort_order ASC, id ASC`, [roomId]);
        const amenitiesRes = await db.query(`SELECT a.id, a.name, a.category, a.icon_key
       FROM room_amenities ra
       JOIN amenities a ON a.id = ra.amenity_id
       WHERE ra.room_id = $1 AND a.is_active = TRUE
       ORDER BY a.category ASC, a.name ASC`, [roomId]);
        return sendSuccess(reply, request, {
            id: Number(r.id),
            room_code: r.room_code,
            title: r.title,
            room_type: {
                id: Number(r.room_type_id),
                name: r.room_type_name,
                description: r.room_type_description,
            },
            floor: r.floor,
            size_m2: Number(r.size_m2),
            size_label: r.size_label || null,
            max_occupancy: r.max_occupancy,
            monthly_price: Number(r.monthly_price),
            booking_fee: Number(r.booking_fee),
            total_before_checkin: Number(r.monthly_price) + Number(r.booking_fee),
            description: r.description,
            house_rules: r.house_rules,
            status: r.status,
            is_featured: r.is_featured,
            available_since: r.available_since,
            images: imagesRes.rows.map((img) => ({
                id: Number(img.id),
                url: `/storage/${img.file_path}`,
                alt_text: img.alt_text,
                is_cover: img.is_cover,
                sort_order: img.sort_order,
            })),
            amenities: amenitiesRes.rows.map((a) => ({
                id: Number(a.id),
                name: a.name,
                category: a.category,
                icon_key: a.icon_key,
            })),
            rules_and_deadlines: {
                booking_fee_deadline_hours: r.booking_fee_deadline_hours_override ?? r.booking_fee_deadline_hours,
                first_rent_deadline_days: r.first_rent_deadline_days_override ?? r.first_rent_deadline_days,
                rejection_grace_hours: r.rejection_grace_hours,
                monthly_due_day: r.payment_due_day_override ?? r.monthly_due_day,
                min_duration_months: r.min_duration_months,
                max_duration_months: r.max_duration_months,
                booking_policy: r.booking_policy,
                cancellation_policy: r.cancellation_policy,
                refund_policy: r.refund_policy,
                policy_version: r.policy_version,
            },
        });
    });
    // GET /public/banners
    app.get('/public/banners', { preHandler: [optionalAuth] }, async (request, reply) => {
        const db = getPool();
        let isResident = false;
        if (request.authUser) {
            const occ = await db.query(`SELECT id FROM bookings WHERE user_id = $1 AND status = 'OCCUPIED' LIMIT 1`, [request.authUser.id]);
            isResident = occ.rows.length > 0 || request.authUser.role === 'ADMIN';
        }
        const audiences = isResident ? ['PUBLIC', 'RESIDENTS', 'ALL'] : ['PUBLIC', 'ALL'];
        const res = await db.query(`SELECT id, title, description, image_path, button_label, target_type, target_value, audience, sort_order
       FROM banners
       WHERE is_active = TRUE AND status = 'PUBLISHED'
         AND audience = ANY($1::text[])
         AND (start_at IS NULL OR start_at <= NOW())
         AND (end_at IS NULL OR end_at >= NOW())
       ORDER BY sort_order ASC, id DESC`, [audiences]);
        return sendSuccess(reply, request, res.rows.map((b) => ({
            id: Number(b.id),
            title: b.title,
            description: b.description,
            image_url: `/storage/${b.image_path}`,
            button_label: b.button_label,
            target_type: b.target_type,
            target_value: b.target_value,
            audience: b.audience,
        })));
    });
    // GET /public/news
    app.get('/public/news', async (request, reply) => {
        const db = getPool();
        const res = await db.query(`SELECT n.id, n.title, n.slug, n.summary, n.thumbnail_path, n.published_at, u.name AS author_name
       FROM news_posts n
       JOIN users u ON u.id = n.author_id
       WHERE n.status = 'PUBLISHED' AND (n.published_at IS NULL OR n.published_at <= NOW())
       ORDER BY n.published_at DESC NULLS LAST, n.id DESC`);
        return sendSuccess(reply, request, res.rows.map((n) => ({
            id: Number(n.id),
            title: n.title,
            slug: n.slug,
            summary: n.summary,
            thumbnail_url: n.thumbnail_path ? `/storage/${n.thumbnail_path}` : null,
            published_at: n.published_at,
            author_name: n.author_name,
        })));
    });
    // GET /public/news/:id
    app.get('/public/news/:id', async (request, reply) => {
        const { id } = request.params;
        const db = getPool();
        const res = await db.query(`SELECT n.id, n.title, n.slug, n.summary, n.content, n.thumbnail_path, n.published_at, u.name AS author_name
       FROM news_posts n
       JOIN users u ON u.id = n.author_id
       WHERE n.id = $1 AND n.status = 'PUBLISHED' AND (n.published_at IS NULL OR n.published_at <= NOW())`, [Number(id)]);
        if (res.rows.length === 0) {
            throw new AppError(404, 'NEWS_NOT_FOUND', 'Berita tidak ditemukan.');
        }
        const n = res.rows[0];
        return sendSuccess(reply, request, {
            id: Number(n.id),
            title: n.title,
            slug: n.slug,
            summary: n.summary,
            content: n.content,
            thumbnail_url: n.thumbnail_path ? `/storage/${n.thumbnail_path}` : null,
            published_at: n.published_at,
            author_name: n.author_name,
        });
    });
    // GET /public/announcements (AUDIENCE filtering: PUBLIC/RESIDENTS/ALL + period)
    app.get('/public/announcements', { preHandler: [optionalAuth] }, async (request, reply) => {
        const db = getPool();
        let isResident = false;
        if (request.authUser) {
            if (request.authUser.role === 'ADMIN') {
                isResident = true;
            }
            else {
                const occ = await db.query(`SELECT id FROM bookings WHERE user_id = $1 AND status = 'OCCUPIED' LIMIT 1`, [request.authUser.id]);
                isResident = occ.rows.length > 0;
            }
        }
        const audiences = isResident ? ['PUBLIC', 'RESIDENTS', 'ALL'] : ['PUBLIC', 'ALL'];
        const res = await db.query(`SELECT id, title, content, audience, priority, start_at, end_at, created_at
       FROM announcements
       WHERE is_active = TRUE AND status = 'PUBLISHED'
         AND audience = ANY($1::text[])
         AND (start_at IS NULL OR start_at <= NOW())
         AND (end_at IS NULL OR end_at >= NOW())
       ORDER BY CASE priority WHEN 'URGENT' THEN 0 WHEN 'HIGH' THEN 1 WHEN 'NORMAL' THEN 2 ELSE 3 END,
                created_at DESC`, [audiences]);
        return sendSuccess(reply, request, res.rows.map((a) => ({ ...a, id: Number(a.id) })));
    });
}
//# sourceMappingURL=public.routes.js.map