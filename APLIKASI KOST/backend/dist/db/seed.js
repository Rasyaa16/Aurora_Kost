import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';
import { env } from '../config/env.js';
import { hashPassword } from '../utils/crypto.js';
import { getPool, withTransaction } from './pool.js';
import { runMigrations } from './migrate.js';
const __dirname = path.dirname(fileURLToPath(import.meta.url));
/**
 * Generates a lightweight gradient PNG buffer for non-room fallback assets (banners/news/proofs).
 */
function createSeedPng(width, height, rgbTop, rgbBottom) {
    const raw = Buffer.alloc(height * (1 + width * 3));
    for (let y = 0; y < height; y++) {
        const rowStart = y * (1 + width * 3);
        raw[rowStart] = 0;
        const t = y / Math.max(1, height - 1);
        const r = Math.round(rgbTop[0] + (rgbBottom[0] - rgbTop[0]) * t);
        const g = Math.round(rgbTop[1] + (rgbBottom[1] - rgbTop[1]) * t);
        const b = Math.round(rgbTop[2] + (rgbBottom[2] - rgbTop[2]) * t);
        for (let x = 0; x < width; x++) {
            const px = rowStart + 1 + x * 3;
            raw[px] = r;
            raw[px + 1] = g;
            raw[px + 2] = b;
        }
    }
    const crcTable = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
        let c = n;
        for (let k = 0; k < 8; k++) {
            c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
        }
        crcTable[n] = c >>> 0;
    }
    const crc32 = (buf) => {
        let c = 0xffffffff;
        for (let i = 0; i < buf.length; i++) {
            c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
        }
        return (c ^ 0xffffffff) >>> 0;
    };
    const chunk = (type, data) => {
        const len = Buffer.alloc(4);
        len.writeUInt32BE(data.length, 0);
        const typeBuf = Buffer.from(type, 'ascii');
        const crcBuf = Buffer.alloc(4);
        crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
        return Buffer.concat([len, typeBuf, data, crcBuf]);
    };
    const ihdr = Buffer.alloc(13);
    ihdr.writeUInt32BE(width, 0);
    ihdr.writeUInt32BE(height, 4);
    ihdr[8] = 8;
    ihdr[9] = 2;
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = 0;
    const compressed = zlib.deflateSync(raw);
    return Buffer.concat([
        Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
        chunk('IHDR', ihdr),
        chunk('IDAT', compressed),
        chunk('IEND', Buffer.alloc(0)),
    ]);
}
async function ensureSeedAsset(relativePath, top, bottom) {
    const fullPath = path.join(env.storageDir, relativePath);
    await fs.mkdir(path.dirname(fullPath), { recursive: true });
    const png = createSeedPng(320, 200, top, bottom);
    await fs.writeFile(fullPath, png);
    return { relativePath, size: png.length };
}
async function resolveAssetsRoomsDir() {
    const candidates = [
        path.resolve(process.cwd(), 'assets/rooms'),
        path.resolve(__dirname, '../../assets/rooms'),
    ];
    for (const dir of candidates) {
        try {
            await fs.access(dir);
            return dir;
        }
        catch {
            // try next candidate
        }
    }
    throw new Error(`Direktori assets/rooms tidak ditemukan di: ${candidates.join(', ')}`);
}
async function copyRealRoomPhoto(assetsDir, fileName) {
    const srcPath = path.join(assetsDir, fileName);
    const relativePath = `public/rooms/${fileName}`;
    const destPath = path.join(env.storageDir, relativePath);
    await fs.mkdir(path.dirname(destPath), { recursive: true });
    await fs.copyFile(srcPath, destPath);
    const st = await fs.stat(destPath);
    return { relativePath, size: st.size };
}
async function populateCatalogAndDemoData(db, opts) {
    const { propertyId, adminId, residentId, userId } = opts;
    const assetsDir = await resolveAssetsRoomsDir();
    // Room types: Kost-Kostan (Lantai 2) & Kontrakan (Lantai 1)
    const rtKost = (await db.query(`INSERT INTO room_types (property_id, name, description, sort_order)
       VALUES ($1, 'Kost-Kostan', 'Kamar kost di lantai 2.', 1) RETURNING id`, [propertyId])).rows[0].id;
    const rtKontrakan = (await db.query(`INSERT INTO room_types (property_id, name, description, sort_order)
       VALUES ($1, 'Kontrakan', 'Unit kontrakan di lantai 1.', 2) RETURNING id`, [propertyId])).rows[0].id;
    // Amenities matching DATA KAMAR KOS & KONTRAKAN
    const amenityDefs = [
        ['Kipas angin', 'KAMAR', 'ac_unit'],
        ['Kasur, bantal, guling, dan sprei', 'FURNITUR', 'bed'],
        ['Kamar mandi dalam', 'KAMAR', 'bathtub'],
        ['Meja', 'FURNITUR', 'desk'],
        ['Lemari', 'FURNITUR', 'inventory_2'],
        ['Dapur', 'UMUM', 'kitchen'],
    ];
    const amenityIds = {};
    for (const [name, category, iconKey] of amenityDefs) {
        const res = await db.query(`INSERT INTO amenities (property_id, name, category, icon_key)
       VALUES ($1, $2, $3, $4) RETURNING id`, [propertyId, name, category, iconKey]);
        amenityIds[name] = res.rows[0].id;
    }
    const kostAmenities = [
        'Kipas angin',
        'Kasur, bantal, guling, dan sprei',
        'Kamar mandi dalam',
        'Meja',
        'Lemari',
    ];
    const kontrakanAmenities = ['Kipas angin', 'Kamar mandi dalam', 'Dapur'];
    // 10 Units (7 Kost-Kostan + 3 Kontrakan) matching exact user specification
    const roomsSpec = [
        {
            code: '58 A',
            title: 'Kost 58 A',
            typeId: rtKost,
            floor: 2,
            size: 2.5,
            sizeLabel: '2,5 m²',
            occ: 1,
            price: 1000000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: true,
            featuredOrder: 1,
            amenities: kostAmenities,
            depanFile: 'kost-58-a-depan.jpeg',
            isiFile: 'kost-58-a-isi-kamar.jpeg',
        },
        {
            code: '58 B',
            title: 'Kost 58 B',
            typeId: rtKost,
            floor: 2,
            size: 2.5,
            sizeLabel: '2,5 m²',
            occ: 1,
            price: 1000000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: false,
            featuredOrder: 0,
            amenities: kostAmenities,
            depanFile: 'kost-58-b-depan.jpeg',
            isiFile: 'kost-58-b-isi-kamar.jpeg',
        },
        {
            code: '58 C',
            title: 'Kost 58 C',
            typeId: rtKost,
            floor: 2,
            size: 2.5,
            sizeLabel: '2,5 m²',
            occ: 1,
            price: 1000000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: false,
            featuredOrder: 0,
            amenities: kostAmenities,
            depanFile: 'kost-58-c-depan.jpeg',
            isiFile: 'kost-58-c-isi-kamar.jpeg',
        },
        {
            code: '58 D',
            title: 'Kost 58 D',
            typeId: rtKost,
            floor: 2,
            size: 3.0,
            sizeLabel: '3 m²',
            occ: 1,
            price: 1200000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: true,
            featuredOrder: 2,
            amenities: kostAmenities,
            depanFile: 'kost-58-d-depan.jpeg',
            isiFile: 'kost-58-d-isi-kamar.jpeg',
        },
        {
            code: '58 E',
            title: 'Kost 58 E',
            typeId: rtKost,
            floor: 2,
            size: 3.0,
            sizeLabel: '3 m²',
            occ: 1,
            price: 1200000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: false,
            featuredOrder: 0,
            amenities: kostAmenities,
            depanFile: 'kost-58-e-depan.jpeg',
            isiFile: 'kost-58-e-isi-kamar.jpeg',
        },
        {
            code: '58 F',
            title: 'Kost 58 F',
            typeId: rtKost,
            floor: 2,
            size: 3.0,
            sizeLabel: '3 m²',
            occ: 1,
            price: 1200000,
            fee: 100000,
            status: 'OCCUPIED',
            featured: false,
            featuredOrder: 0,
            amenities: kostAmenities,
            depanFile: 'kost-58-f-depan.jpeg',
            isiFile: 'kost-58-f-isi-kamar.jpeg',
        },
        {
            code: '58 1',
            title: 'Kost 58 1',
            typeId: rtKost,
            floor: 2,
            size: 2.5,
            sizeLabel: '2,5 m²',
            occ: 1,
            price: 1000000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: false,
            featuredOrder: 0,
            amenities: kostAmenities,
            depanFile: 'kost-58-1-depan.jpeg',
            isiFile: 'kost-58-1-isi-kamar.jpeg',
        },
        {
            code: '58 2',
            title: 'Kontrakan 58 2',
            typeId: rtKontrakan,
            floor: 1,
            size: 20.0,
            sizeLabel: '2,5 m × 8 m',
            occ: 2,
            price: 1300000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: true,
            featuredOrder: 3,
            amenities: kontrakanAmenities,
            depanFile: 'kontrakan-58-2-depan.jpeg',
            isiFile: 'kontrakan-58-2-isi-kamar.jpeg',
        },
        {
            code: '58 3',
            title: 'Kontrakan 58 3',
            typeId: rtKontrakan,
            floor: 1,
            size: 20.0,
            sizeLabel: '2,5 m × 8 m',
            occ: 2,
            price: 1300000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: false,
            featuredOrder: 0,
            amenities: kontrakanAmenities,
            depanFile: 'kontrakan-58-3-depan.jpeg',
            isiFile: 'kontrakan-58-3-isi-kamar.jpeg',
        },
        {
            code: '58 4',
            title: 'Kontrakan 58 4',
            typeId: rtKontrakan,
            floor: 1,
            size: 24.0,
            sizeLabel: '3 m × 8 m',
            occ: 2,
            price: 1400000,
            fee: 100000,
            status: 'AVAILABLE',
            featured: false,
            featuredOrder: 0,
            amenities: kontrakanAmenities,
            depanFile: 'kontrakan-58-4-depan.jpeg',
            isiFile: 'kontrakan-58-4-isi-kamar.jpeg',
        },
    ];
    const roomIdsByCode = {};
    for (const r of roomsSpec) {
        const res = await db.query(`INSERT INTO rooms (
        property_id, room_type_id, room_code, title, floor, size_m2, size_label, max_occupancy,
        monthly_price, booking_fee, description, house_rules, status, is_featured, featured_order, available_since
      ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,NOW()) RETURNING id`, [
            propertyId,
            r.typeId,
            r.code,
            r.title,
            r.floor,
            r.size,
            r.sizeLabel,
            r.occ,
            r.price,
            r.fee,
            '', // Deskripsi dikosongkan sesuai permintaan; fitur edit deskripsi tetap aktif
            'Tidak merokok di dalam kamar. Menjaga kebersihan kamar dan fasilitas bersama.',
            r.status,
            r.featured,
            r.featuredOrder,
        ]);
        const roomId = res.rows[0].id;
        roomIdsByCode[r.code] = roomId;
        for (const amName of r.amenities) {
            await db.query('INSERT INTO room_amenities (room_id, amenity_id) VALUES ($1, $2)', [roomId, amenityIds[amName]]);
        }
        const imgDepan = await copyRealRoomPhoto(assetsDir, r.depanFile);
        const imgIsi = await copyRealRoomPhoto(assetsDir, r.isiFile);
        await db.query(`INSERT INTO room_images (room_id, file_path, mime_type, file_size, alt_text, is_cover, sort_order)
       VALUES
         ($1, $2, 'image/jpeg', $3, 'Depan', TRUE, 0),
         ($1, $4, 'image/jpeg', $5, 'Isi Kamar', FALSE, 1)`, [roomId, imgDepan.relativePath, imgDepan.size, imgIsi.relativePath, imgIsi.size]);
    }
    // Dummy payment accounts
    const bcaId = (await db.query(`INSERT INTO payment_accounts (property_id, bank_name, account_number, account_holder, branch, is_active, display_order)
       VALUES ($1, 'BCA (Dummy)', '1234567890', 'Ibu Ita - Aurora Kost', 'KCP Kebayoran Lama', TRUE, 1) RETURNING id`, [propertyId])).rows[0].id;
    await db.query(`INSERT INTO payment_accounts (property_id, bank_name, account_number, account_holder, branch, is_active, display_order)
     VALUES ($1, 'BRI (Dummy)', '0987654321', 'Ibu Ita - Aurora Kost', 'KC Pondok Pinang', TRUE, 2)`, [propertyId]);
    // Active OCCUPIED demo booking for resident Raka in Kost 58 F
    const occupiedRoomId = roomIdsByCode['58 F'];
    const bookingRes = await db.query(`INSERT INTO bookings (
      booking_code, property_id, user_id, room_id,
      room_code_snapshot, room_title_snapshot, room_type_snapshot,
      checkin_date, duration_months, planned_end_date, actual_checkin_at,
      monthly_price_snapshot, booking_fee_snapshot, total_first_month_due_snapshot,
      house_rules_snapshot, policy_version_snapshot, payment_due_day_snapshot,
      status
    ) VALUES (
      'AUR-261101-SEED01', $1, $2, $3,
      '58 F', 'Kost 58 F', 'Kost-Kostan',
      '2026-11-01', 6, '2027-05-01', '2026-11-01T07:00:00Z',
      1200000.00, 100000.00, 1200000.00,
      'Tidak merokok di dalam kamar. Menjaga kebersihan kamar dan fasilitas bersama.', 'v1.2', 5,
      'OCCUPIED'
    ) RETURNING id`, [propertyId, residentId, occupiedRoomId]);
    const bookingId = bookingRes.rows[0].id;
    await db.query(`INSERT INTO booking_status_histories (booking_id, from_status, to_status, changed_by, reason)
     VALUES
      ($1, NULL, 'WAITING_BOOKING_FEE', $2, 'Booking dibuat'),
      ($1, 'WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT', $3, 'Booking fee diverifikasi'),
      ($1, 'WAITING_FIRST_MONTH_RENT', 'READY_TO_CHECK_IN', $3, 'Sewa bulan pertama diverifikasi'),
      ($1, 'READY_TO_CHECK_IN', 'OCCUPIED', $3, 'Check-in penghuni diselesaikan')`, [bookingId, residentId, adminId]);
    const proofPng = createSeedPng(240, 320, [240, 244, 248], [210, 224, 238]);
    const proofRel = 'private/proofs/seed-proof.png';
    const proofFull = path.join(env.storageDir, proofRel);
    await fs.mkdir(path.dirname(proofFull), { recursive: true });
    await fs.writeFile(proofFull, proofPng);
    await db.query(`INSERT INTO payments (
      booking_id, payment_account_id, user_id, payment_type, amount, sender_name,
      external_reference, proof_file_path, proof_mime_type, proof_file_size,
      status, verified_at, verified_by, payment_account_snapshot
    ) VALUES
      ($1, $2, $3, 'BOOKING_FEE', 100000.00, 'Raka Pratama', 'TRF-BF-001', $4, 'image/png', $5, 'VERIFIED', NOW() - INTERVAL '36 days', $6, '{"bank_name":"BCA (Dummy)","account_number":"1234567890","account_holder":"Ibu Ita - Aurora Kost"}'::jsonb),
      ($1, $2, $3, 'FIRST_MONTH_RENT', 1200000.00, 'Raka Pratama', 'TRF-FM-001', $4, 'image/png', $5, 'VERIFIED', NOW() - INTERVAL '35 days', $6, '{"bank_name":"BCA (Dummy)","account_number":"1234567890","account_holder":"Ibu Ita - Aurora Kost"}'::jsonb)`, [bookingId, bcaId, residentId, proofRel, proofPng.length, adminId]);
    const invoicesData = [
        [2, 'INV-2612-0001', '2026-12-01', '2026-12-31', '2026-12-05', 'UNPAID'],
        [3, 'INV-2701-0001', '2027-01-01', '2027-01-31', '2027-01-05', 'UNPAID'],
        [4, 'INV-2702-0001', '2027-02-01', '2027-02-28', '2027-02-05', 'UNPAID'],
        [5, 'INV-2703-0001', '2027-03-01', '2027-03-31', '2027-03-05', 'UNPAID'],
        [6, 'INV-2704-0001', '2027-04-01', '2027-04-30', '2027-04-05', 'UNPAID'],
    ];
    for (const [bm, invNo, pStart, pEnd, due, st] of invoicesData) {
        await db.query(`INSERT INTO rent_invoices (booking_id, invoice_number, billing_period_start, billing_period_end, billing_month, due_date, amount, status)
       VALUES ($1, $2, $3, $4, $5, $6, 1200000.00, $7)`, [bookingId, invNo, pStart, pEnd, bm, due, st]);
    }
    // Sample facility report for Raka
    const repRes = await db.query(`INSERT INTO reports (report_code, property_id, room_id, booking_id, user_id, category, title, description, priority, status)
     VALUES ('REP-261205-001', $1, $2, $3, $4, 'LISTRIK', 'Kipas angin berputar pelan', 'Kipas angin di kamar 58 F berputar pelan meski sudah di kecepatan maksimal.', 'MEDIUM', 'PROCESSING')
     RETURNING id`, [propertyId, occupiedRoomId, bookingId, residentId]);
    await db.query(`INSERT INTO report_status_histories (report_id, from_status, to_status, response, assigned_to, changed_by)
     VALUES
      ($1, NULL, 'REPORTED', 'Laporan diterima sistem.', NULL, $2),
      ($1, 'REPORTED', 'PROCESSING', 'Petugas dijadwalkan untuk pengecekan kipas angin.', 'Budi Teknisi', $3)`, [repRes.rows[0].id, residentId, adminId]);
    // Banners & Announcements
    const bannerImg1 = await ensureSeedAsset('public/banners/banner-welcome.png', [17, 24, 58], [13, 148, 136]);
    const bannerImg2 = await ensureSeedAsset('public/banners/banner-suite.png', [49, 46, 129], [217, 119, 6]);
    await db.query('DELETE FROM banners WHERE property_id = $1', [propertyId]);
    await db.query(`INSERT INTO banners (property_id, title, description, image_path, button_label, target_type, target_value, audience, status, sort_order, created_by)
     VALUES
      ($1, 'Selamat Datang di Aurora Kost', 'Tersedia kamar kost lantai 2 & unit kontrakan lantai 1 di Pondok Pinang, Jakarta Selatan.', $2, 'Lihat Unit', 'INTERNAL', '/rooms', 'ALL', 'PUBLISHED', 1, $3),
      ($1, 'Tersedia Kontrakan 58 2 (2,5 m × 8 m)', 'Unit kontrakan lantai 1 dilengkapi kipas angin, kamar mandi dalam, dan dapur.', $4, 'Lihat Unit', 'ROOM', $5, 'PUBLIC', 'PUBLISHED', 2, $3)`, [propertyId, bannerImg1.relativePath, adminId, bannerImg2.relativePath, String(roomIdsByCode['58 2'])]);
    await db.query('DELETE FROM announcements WHERE property_id = $1', [propertyId]);
    await db.query(`INSERT INTO announcements (property_id, title, content, audience, priority, status, is_active, created_by)
     VALUES
      ($1, 'Pendaftaran Penghuni Baru Dibuka', 'Tersedia kamar Kost-Kostan (Rp1.000.000 - Rp1.200.000/bln) dan unit Kontrakan (Rp1.300.000 - Rp1.400.000/bln) dengan booking fee Rp100.000.', 'PUBLIC', 'NORMAL', 'PUBLISHED', TRUE, $2),
      ($1, 'Pemberitahuan Pembayaran Tagihan Bulanan', 'Mohon melakukan pembayaran tagihan sewa bulanan sebelum tanggal jatuh tempo melalui rekening resmi Aurora Kost.', 'RESIDENTS', 'HIGH', 'PUBLISHED', TRUE, $2),
      ($1, 'Jam Layanan Pengelola Hari Minggu', 'Pada hari Minggu layanan administrasi buka pukul 09:00 - 17:00 WIB. Untuk info hubungi WhatsApp 08988432265.', 'ALL', 'NORMAL', 'PUBLISHED', TRUE, $2)`, [propertyId, adminId]);
    await db.query(`INSERT INTO notifications (user_id, type, title, body, reference_type, reference_id, idempotency_key)
     VALUES
      ($1, 'INVOICE_REMINDER', 'Pengingat Tagihan Desember', 'Tagihan INV-2612-0001 untuk kamar 58 F sebesar Rp1.200.000 jatuh tempo pada 5 Desember 2026.', 'RENT_INVOICE', 1, 'seed-notif-raka-1'),
      ($2, 'WELCOME', 'Selamat Datang di Aurora Kost', 'Akun Anda aktif! Jelajahi kamar kost dan unit kontrakan yang tersedia.', 'USER', $2, 'seed-notif-nadia-1')
     ON CONFLICT (user_id, idempotency_key) WHERE idempotency_key IS NOT NULL DO NOTHING`, [residentId, userId]);
}
export async function seedDatabase(db = getPool()) {
    await runMigrations(db);
    const existingProp = await db.query('SELECT id FROM properties LIMIT 1');
    if (existingProp.rows.length > 0) {
        console.log('[seed] Database already seeded. Skipping.');
        return;
    }
    // 1. Property: Aurora Kost (Alamat & kontak nyata)
    const propRes = await db.query(`INSERT INTO properties (
      name, tagline, address, city, province, postal_code,
      latitude, longitude, location_notes,
      phone, whatsapp, email, description, timezone,
      default_booking_fee, booking_fee_deadline_hours, first_rent_deadline_days,
      rejection_grace_hours, min_duration_months, max_duration_months, monthly_due_day,
      checkin_time, checkout_time, general_rules, booking_policy,
      cancellation_policy, refund_policy, terms_of_service, privacy_policy, policy_version, faq_items
    ) VALUES (
      'Aurora Kost',
      'Kost-Kostan & Kontrakan Nyaman di Pondok Pinang',
      'Jl. Masjid Darussalam Blk. C No.58, RT.12/RW.2, Pd. Pinang, Kec. Kebayoran Lama',
      'Jakarta Selatan',
      'DKI Jakarta',
      '12310',
      -6.2699200,
      106.7745100,
      'Lokasi strategis di Pondok Pinang, Kebayoran Lama, Jakarta Selatan.',
      '08988432265',
      '628988432265',
      'admin@aurorakost.id',
      'Aurora Kost menyediakan kamar kost-kostan di lantai 2 dan unit kontrakan di lantai 1 dengan pengelolaan digital yang praktis dan transparan.',
      'Asia/Jakarta',
      100000.00,
      24,
      3,
      24,
      1,
      24,
      5,
      '14:00',
      '12:00',
      '1. Menjaga ketenangan dan kebersihan area kost maupun kontrakan.\n2. Dilarang merusak inventaris kamar/unit.\n3. Tamu wajib melapor kepada pengelola sesuai tata tertib.',
      'Booking fee sebesar Rp100.000 dibayarkan maksimal 24 jam setelah konfirmasi untuk mengunci kamar. Booking fee bersifat terpisah dan tidak mengurangi biaya sewa bulan pertama. Sewa bulan pertama dibayar penuh maksimal 3 hari setelah booking fee diverifikasi.',
      'Pembatalan sebelum pembayaran booking fee tidak dikenakan biaya. Pembatalan sukarela setelah booking fee terverifikasi tidak otomatis refundable dan akan ditinjau oleh Admin sesuai kebijakan tertulis.',
      'Refund diproses secara manual melalui transfer bank oleh Admin apabila booking kadaluarsa setelah booking fee terverifikasi atau pembatalan oleh pihak pengelola.',
      'Dengan mendaftar dan menggunakan layanan Aurora Kost, pengguna setuju untuk memberikan data yang akurat, mematuhi tata tertib hunian, dan melakukan transaksi melalui rekening yang tercantum di aplikasi.',
      'Aurora Kost menjaga kerahasiaan data pribadi pengguna dan bukti transfer serta menyimpannya untuk kepentingan administrasi kost.',
      'v1.2',
      $1::jsonb
    ) RETURNING id`, [
        JSON.stringify([
            {
                question: 'Apakah booking fee mengurangi biaya sewa bulan pertama?',
                answer: 'Tidak. Booking fee Rp100.000 adalah biaya reservasi terpisah untuk mengunci kamar dan tidak mengurangi sewa bulan pertama.',
            },
            {
                question: 'Berapa batas waktu pembayaran setelah booking dibuat?',
                answer: 'Booking fee wajib dibayar dalam 24 jam. Setelah diverifikasi, sewa bulan pertama wajib dilunasi dalam 3 hari.',
            },
            {
                question: 'Bagaimana jika bukti pembayaran ditolak Admin?',
                answer: 'Anda mendapatkan masa tenggang 24 jam sejak penolakan untuk mengunggah ulang bukti transfer yang valid.',
            },
        ]),
    ]);
    const propertyId = propRes.rows[0].id;
    const hours = [
        [0, '09:00', '17:00', false, 'Layanan admin terbatas hari Minggu'],
        [1, '08:00', '20:00', false, 'Operasional normal'],
        [2, '08:00', '20:00', false, 'Operasional normal'],
        [3, '08:00', '20:00', false, 'Operasional normal'],
        [4, '08:00', '20:00', false, 'Operasional normal'],
        [5, '08:00', '20:00', false, 'Operasional normal'],
        [6, '09:00', '18:00', false, 'Operasional akhir pekan'],
    ];
    for (const [weekday, open, close, isClosed, note] of hours) {
        await db.query(`INSERT INTO property_operating_hours (property_id, weekday, open_time, close_time, is_closed, note)
       VALUES ($1, $2, $3, $4, $5, $6)`, [propertyId, weekday, open, close, isClosed, note]);
    }
    // Users
    const adminRes = await db.query(`INSERT INTO users (name, email, phone, password_hash, role, account_status, email_verified_at)
     VALUES ('Pengelola Aurora Kost', 'admin@aurorakost.id', '08988432265', $1, 'ADMIN', 'ACTIVE', NOW())
     RETURNING id`, [hashPassword('AdminAurora123!')]);
    const adminId = adminRes.rows[0].id;
    const residentRes = await db.query(`INSERT INTO users (name, email, phone, password_hash, role, account_status, email_verified_at)
     VALUES ('Raka Pratama', 'raka@aurorakost.id', '081298765432', $1, 'USER', 'ACTIVE', NOW())
     RETURNING id`, [hashPassword('Penghuni123!')]);
    const residentId = residentRes.rows[0].id;
    const userRes = await db.query(`INSERT INTO users (name, email, phone, password_hash, role, account_status, email_verified_at)
     VALUES ('Nadia Putri', 'nadia@aurorakost.id', '081355667788', $1, 'USER', 'ACTIVE', NOW())
     RETURNING id`, [hashPassword('UserAurora123!')]);
    const userId = userRes.rows[0].id;
    await populateCatalogAndDemoData(db, { propertyId, adminId, residentId, userId });
    const newsImg1 = await ensureSeedAsset('public/news/news-tips.png', [15, 118, 110], [30, 58, 138]);
    await db.query(`INSERT INTO news_posts (property_id, title, slug, summary, content, thumbnail_path, author_id, status, published_at)
     VALUES
      ($1, 'Tips Memilih Kamar Kost yang Nyaman untuk Mahasiswa & Pekerja', 'tips-memilih-kamar-kost-nyaman', 'Panduan praktis memilih kamar kost atau kontrakan dengan fasilitas sesuai kebutuhan.', 'Pastikan Anda memeriksa fasilitas kamar mandi dalam, ukuran kamar, serta kejelasan aturan booking fee dan tagihan bulanan di aplikasi Aurora Kost.', $2, $3, 'PUBLISHED', NOW() - INTERVAL '2 days'),
      ($1, 'Informasi Layanan Pemeliharaan Kost & Kontrakan', 'informasi-layanan-pemeliharaan', 'Penghuni dapat melaporkan kendala fasilitas langsung melalui menu Laporan Fasilitas.', 'Setiap laporan kerusakan yang dikirim oleh penghuni aktif akan langsung masuk ke antrean pengelola untuk ditindaklanjuti.', $2, $3, 'PUBLISHED', NOW() - INTERVAL '1 day')`, [propertyId, newsImg1.relativePath, adminId]);
    await db.query(`INSERT INTO policy_consents (user_id, consent_type, policy_version) VALUES ($1, 'REGISTRATION', 'v1.2'), ($2, 'REGISTRATION', 'v1.2')`, [residentId, userId]);
    console.log('[seed] Aurora Kost seed completed.');
}
/**
 * Replaces existing rooms/room_types/amenities/payment_accounts with the updated Kost & Kontrakan catalog
 * while preserving user accounts.
 */
export async function syncCatalog() {
    await runMigrations();
    await withTransaction(async (client) => {
        const propRes = await client.query('SELECT id FROM properties ORDER BY id ASC LIMIT 1');
        if (propRes.rows.length === 0) {
            throw new Error('Property belum ada. Jalankan seedDatabase() terlebih dahulu.');
        }
        const propertyId = propRes.rows[0].id;
        await client.query(`UPDATE properties
       SET address = 'Jl. Masjid Darussalam Blk. C No.58, RT.12/RW.2, Pd. Pinang, Kec. Kebayoran Lama',
           city = 'Jakarta Selatan',
           province = 'DKI Jakarta',
           postal_code = '12310',
           location_notes = 'Lokasi strategis di Pondok Pinang, Kebayoran Lama, Jakarta Selatan.',
           phone = '08988432265',
           whatsapp = '628988432265',
           default_booking_fee = 100000.00,
           booking_policy = 'Booking fee sebesar Rp100.000 dibayarkan maksimal 24 jam setelah konfirmasi untuk mengunci kamar. Booking fee bersifat terpisah dan tidak mengurangi biaya sewa bulan pertama. Sewa bulan pertama dibayar penuh maksimal 3 hari setelah booking fee diverifikasi.',
           updated_at = NOW()
       WHERE id = $1`, [propertyId]);
        const adminRes = await client.query(`SELECT id FROM users WHERE role = 'ADMIN' ORDER BY id ASC LIMIT 1`);
        const residentRes = await client.query(`SELECT id FROM users WHERE LOWER(email) = 'raka@aurorakost.id' LIMIT 1`);
        const nadiaRes = await client.query(`SELECT id FROM users WHERE LOWER(email) = 'nadia@aurorakost.id' LIMIT 1`);
        const adminId = adminRes.rows[0].id;
        const residentId = residentRes.rows[0]?.id ?? adminId;
        const userId = nadiaRes.rows[0]?.id ?? residentId;
        await client.query(`DELETE FROM reports`);
        await client.query(`DELETE FROM refunds`);
        await client.query(`DELETE FROM payments`);
        await client.query(`DELETE FROM rent_invoices`);
        await client.query(`DELETE FROM bookings`);
        await client.query(`DELETE FROM notifications WHERE reference_type IN ('RENT_INVOICE', 'BOOKING', 'PAYMENT', 'REPORT', 'REFUND')`);
        await client.query(`DELETE FROM room_price_histories`);
        await client.query(`DELETE FROM room_images`);
        await client.query(`DELETE FROM room_amenities`);
        await client.query(`DELETE FROM rooms`);
        await client.query(`DELETE FROM amenities`);
        await client.query(`DELETE FROM room_types`);
        await client.query(`DELETE FROM payment_accounts`);
        await populateCatalogAndDemoData(client, { propertyId, adminId, residentId, userId });
    });
    console.log('[sync-rooms] 7 Kamar Kost-Kostan & 3 Unit Kontrakan + foto Depan/Isi Kamar berhasil diperbarui.');
}
const isCli = process.argv[1] &&
    (path.resolve(process.argv[1]).endsWith(path.normalize('db/seed.ts')) ||
        path.resolve(process.argv[1]).endsWith(path.normalize('db/seed.js')));
if (isCli) {
    const isSync = process.argv.includes('--sync-rooms');
    (isSync ? syncCatalog() : seedDatabase())
        .then(async () => {
        await getPool().end();
        process.exit(0);
    })
        .catch(async (err) => {
        console.error('[seed] Failed:', err);
        await getPool().end();
        process.exit(1);
    });
}
//# sourceMappingURL=seed.js.map