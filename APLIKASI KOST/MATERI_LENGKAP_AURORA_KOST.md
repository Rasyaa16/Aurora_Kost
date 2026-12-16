# PANDUAN MASTER LENGKAP: APLIKASI AURORA KOST
## Penjelasan Menyeluruh Aplikasi Nyata (Backend, Database, Mobile/Web, Docker & Skrip) Beserta Teori & Kaitan Makalah/Slide

---

## 1. Wujud Nyata Aplikasi Aurora Kost Saat Ini

Bayangkan aplikasi **Aurora Kost** yang sekarang berjalan di laptop Anda itu seperti sebuah **restoran sungguhan**. Sebuah restoran tidak mungkin hanya punya meja makan tanpa dapur, dan tidak mungkin juga punya dapur tanpa gudang bahan makanan. Di dalam folder proyek `APLIKASI KOST`, Anda membangun tiga bagian utama yang saling berkomunikasi:

Pertama, ada folder **`mobile/`** yang dibuat menggunakan **Flutter dan bahasa Dart**. Ini adalah **Ruang Tamu dan Buku Menu** yang dilihat dan disentuh pengguna. Uniknya, karena Flutter bersifat *multi-platform*, dari satu kode yang sama Anda bisa mencetaknya menjadi aplikasi HP Android (`.apk`), sekaligus menjalankannya di **2 jendela browser Chrome berukuran HP** (`http://localhost:8080`) untuk demo di laptop tanpa emulator berat—jendela kiri sebagai **User/Penghuni**, dan jendela kanan sebagai **Admin/Pengelola**.

Kedua, ada folder **`backend/`** yang ditulis dengan **Node.js, TypeScript, dan framework Fastify**. Ini adalah **Dapur dan Koki**-nya. Setiap kali di aplikasi HP atau Chrome seseorang menekan tombol *"Login"*, *"Cari Kamar"*, atau *"Booking Sekarang"*, aplikasi di layar tidak pernah memutuskan sendiri. Ia mengirim pesan permintaan ke Dapur di `http://localhost:3000/api/v1`, lalu Dapur yang mengecek aturan, menghitung harga, dan menjawab kembali.

Ketiga, ada **Database PostgreSQL (`aurora_kost`)** yang berjalan di kontainer Docker `aurora-kost-db` pada port `5433` laptop. Ini adalah **Brankas dan Lemari Arsip Dapur** yang menyimpan seluruh data permanen ke dalam **30 tabel**.

Saat ini, sistem sudah memakai **data asli Aurora Kost** di Jl. Masjid Darussalam Blk. C No. 58, RT.12/RW.2, Pd. Pinang, Kebayoran Lama, Jakarta Selatan (`08988432265`, booking fee `Rp100.000`, rekening transfer dummy BCA `1234567890` dan BRI `0987654321` a.n. Ibu Ita - Aurora Kost):
- **7 Kamar Kost-Kostan (Lantai 2):** `58 A`, `58 B`, `58 C`, `58 1` (`2,5 m²`, `Rp1.000.000/bln`, `AVAILABLE`) serta `58 D`, `58 E` (`3 m²`, `Rp1.200.000/bln`, `AVAILABLE`) dan `58 F` (`3 m²`, `Rp1.200.000/bln`, `OCCUPIED` oleh akun penghuni demo `raka@aurorakost.id`). Fasilitas: Kipas angin; Kasur, bantal, guling, dan sprei; Kamar mandi dalam; Meja; Lemari.
- **3 Unit Kontrakan (Lantai 1):** `58 2` dan `58 3` (`2,5 m × 8 m`, `Rp1.300.000/bln`, `AVAILABLE`) serta `58 4` (`3 m × 8 m`, `Rp1.400.000/bln`, `AVAILABLE`). Fasilitas: Kipas angin; Kamar mandi dalam; Dapur.
- **Foto & Deskripsi:** Ke-10 unit dilengkapi **20 foto asli** berlabel **`Depan`** (foto pertama) dan **`Isi Kamar`** (foto kedua). Gambar di tiap blok kartu kamar maupun halaman detail bisa langsung diklik menjadi layar penuh tanpa terpotong (`BoxFit.contain`) dan di-zoom (`50%`–`500%`). Deskripsi dikosongkan (`Belum tersedia.` di tampilan user), tetapi kotak edit Deskripsi di form Admin tetap aktif.
- **Akun Demo:** Admin (`admin@aurorakost.id` / `AdminAurora123!`), Calon Penghuni (`nadia@aurorakost.id` / `UserAurora123!`), dan Penghuni Aktif (`raka@aurorakost.id` / `Penghuni123!`).

---

## 2. Teori Penting: Mengapa Dipisah Antara `mobile/` dan `backend/`?

Jika dosen bertanya mengapa aplikasi Flutter tidak langsung saja terhubung ke database PostgreSQL tanpa server API di `backend/`, jawabannya adalah **keamanan** dan **satu sumber kebenaran**.

Jika aplikasi HP langsung berbicara ke database PostgreSQL, maka alamat dan kata sandi database harus ditanam di dalam file `.apk` yang dibagikan ke orang lain. Siapa pun yang membongkar `.apk` tersebut bisa mengambil kata sandinya dan merusak seluruh isi database. Selain itu, jika ada perubahan aturan—seperti batas jam bayar booking fee—pengelola harus memaksa semua orang memperbarui aplikasi mereka.

Dengan arsitektur ***Client–Server*** bergaya **REST API**, seluruh logika bisnis, perhitungan tagihan, validasi izin, dan penguncian kamar berada di `backend/`. Aplikasi `mobile/` hanya berkomunikasi lewat protokol **HTTP** dalam format teks **JSON**: `GET` untuk membaca data, `POST` untuk mengirim data baru atau menjalankan aksi, `PATCH`/`PUT` untuk mengubah data, dan `DELETE` untuk menghapus/mengarsipkan data.

---

## 3. Membongkar Isi `backend/`: Dari Server Menyala Hingga Mengolah Transaksi

### 3.1 Proses Server Menyala dan Penanganan Lalu Lintas
Saat Docker dijalankan, `backend/Dockerfile` membangun aplikasi dalam dua tahap (*multi-stage build*): tahap `builder` mengompilasi TypeScript (`src/`) menjadi JavaScript (`dist/`), lalu tahap produksi membawa kode `dist/`, file migrasi SQL (`src/db/migrations/`), dan foto asli kamar (`assets/rooms/`), kemudian menjalankan `node dist/db/migrate.js && node dist/server.js`.

Pada `backend/src/server.ts`, sistem menyala secara berurutan:
1. Membaca setelan dari `config/env.ts` (`PORT=3000`, `DATABASE_URL`, kunci rahasia JWT, durasi token akses 15 menit & refresh token 30 hari, `STORAGE_DIR`, `CORS_ORIGIN`, `ENABLE_SCHEDULER`).
2. Menjalankan `runMigrations()` (`db/migrate.ts`) yang memeriksa tabel `schema_migrations` lalu mengeksekusi file SQL (`001_initial_schema.sql` dan `002_room_size_label.sql`) yang belum pernah diterapkan.
3. Menjalankan `seedDatabase()` (`db/seed.ts`) jika database masih kosong (juga tersedia mode `--sync-rooms` / `syncCatalog()` untuk memperbarui daftar kamar & foto tanpa menghapus akun pengguna).
4. Merakit server Fastify lewat `buildApp()` (`app.ts`): mendaftarkan `@fastify/cors` (agar Chrome di port `8080` diizinkan mengakses API port `3000` sesuai aturan *Same-Origin Policy*), `@fastify/rate-limit` (mencegah spam login), `@fastify/multipart` (batas upload 5 MB), `@fastify/static` (khusus membuka `storage/public/` agar `storage/private/` tetap terkunci), rute `/health`, penangkap error global `setErrorHandler` + `response.ts`, serta 12 modul rute di bawah `/api/v1`.
5. Menyalakan robot otomatis `startScheduler()` dan mulai menerima request di port `3000`, serta menutup koneksi dengan bersih pada `SIGINT`/`SIGTERM`.

### 3.2 Keamanan Login, Password, dan Unggahan File
Di `utils/crypto.ts`, password tidak pernah disimpan dalam bentuk teks asli. Fungsi `hashPassword` membuat 16 byte teks acak bernama ***salt***, menggabungkannya dengan password, lalu mengacaknya menggunakan `crypto.scryptSync`. Hasil di database berformat `scrypt$salt$hash`, sehingga dua pengguna dengan password sama pun memiliki hash berbeda dan kebal terhadap serangan *rainbow table*. Saat verifikasi (`verifyPassword`), digunakan `crypto.timingSafeEqual` agar waktu perbandingan konstan dan kebal terhadap *timing attack*.

Saat login di `auth.routes.ts`, server mencatat sesi ke tabel `user_sessions` (menyimpan hash `sha256` dari `refresh_token`) dan menerbitkan `access_token` JWT (berlaku 15 menit) serta `refresh_token` (30 hari). Di `middleware/auth.ts`, dibedakan jelas antara **Autentikasi** (`requireAuth` mengecek JWT dan status sesi belum di-logout di `user_sessions`) dan **Otorisasi** (`requireActiveAccount` menolak akun `SUSPENDED`/`INACTIVE`, `requireUser` mencegah Admin membooking kamar, dan `requireAdmin` mengunci endpoint pengelola).

Untuk upload bukti transfer dan foto kerusakan, `utils/fileSecurity.ts` tidak percaya pada akhiran nama file (`.jpg`/`.png`). Fungsi `detectImageSignature` memeriksa **Magic Bytes** asli file: JPEG (`FF D8 FF`), PNG (`89 50 4E 47 0D 0A 1A 0A`), atau WEBP (`RIFF....WEBP`) dengan batas 5 MB. File yang lolos diberi nama `UUID` acak dan disimpan ke `storage/private/proofs/` atau `storage/private/reports/`. Fungsi `resolveStoredFilePath` mencegah *Path Traversal* (`../../`), dan `GET /payments/:id/proof` di `payments.routes.ts` memastikan hanya pemilik pembayaran atau Admin yang bisa mengunduh foto bukti transfer.

### 3.3 Transaksi Atomik, Penguncian Kamar, Snapshot & Robot Otomatis
- **Transaksi ACID (`db/pool.ts` — `withTransaction`):** Membungkus langkah-langkah berantai dengan `BEGIN` ... `COMMIT`, dan langsung menjalankan `ROLLBACK` jika ada error di tengah proses sehingga data tidak pernah masuk setengah-setengah.
- **Anti Rebutan Kamar (`bookings.routes.ts` — `SELECT ... FOR UPDATE OF r`):** Menggunakan *Pessimistic Locking*. Jika dua orang mengklik booking kamar yang sama pada milidetik yang sama, transaksi pertama mengunci baris kamar sampai selesai diubah menjadi `RESERVED`, sedangkan transaksi kedua menunggu lalu otomatis ditolak (`409 Conflict`).
- **Anti Pesanan Ganda (*Idempotency*):** Menggunakan `idempotency_key` agar klik berulang saat internet lambat tidak membuat dua pesanan kembar.
- **Imutabilitas Histori (*Snapshot Data*):** Kolom `*_snapshot` pada `bookings` dan `payment_account_snapshot` pada `payments` menyalin harga, aturan, dan rekening saat transaksi terjadi sehingga kenaikan tarif (yang dicatat ke `room_price_histories`) tidak merusak tagihan penghuni lama.
- **Perhitungan Tanggal Tagihan (`utils/date.ts` — `addMonthsClamped`):** Saat Check-In (`admin.operations.routes.ts`), tagihan bulan ke-2 sampai akhir sewa diterbitkan otomatis secara *idempotent*. Jika masuk pada tanggal 31 Januari, bulan Februari dijepit rapi ke tanggal 28/29 (`addMonthsClamped`) sesuai WIB (`Asia/Jakarta`).
- **Robot Otomatis (`jobs/scheduler.ts`):** `runBookingExpiryJob` melepas kamar pesanan yang melewati `reserved_until` (hanya jika `has_pending_payment = FALSE`) menjadi `EXPIRED`, dan otomatis membuat permohonan `refund` bila `BOOKING_FEE` sudah sempat diverifikasi. `runInvoiceRemindersJob` mengirim pengingat tagihan jatuh tempo pada `H-7`, `H-1`, `H-0`, dan keterlambatan `H+1`, `H+3`, `H+7`, lalu mencatat riwayat eksekusinya ke `scheduler_runs`.
- **Audit Log (`services/audit.ts`):** Mencatat `actor_user_id`, `action`, `old_value`, `new_value`, `reason`, `ip_address`, dan `request_id` ke `admin_audit_logs` (*Non-Repudiation*).

### 3.4 Peran Ke-12 Modul API (`backend/src/modules/`)
`auth` (daftar/login/refresh/logout/reset password), `users` (profil, OTP, dashboard penghuni), `public` (katalog kamar, foto, info properti, banner, berita, pengumuman tanpa login dengan query parameter `$1, $2` anti *SQL Injection*), `bookings` (pemesanan atomik & pembatalan), `payments` (rekening, upload bukti & unduh bukti privat), `invoices` (tagihan bulanan dengan status turunan & `is_oldest_unpaid`), `refunds` (pengajuan & validasi batas refund), `reports` (tiket & foto kerusakan), `notifications` (notifikasi & jumlah belum dibaca), `admin.rooms` (CRUD kamar, foto, label, harga, pengarsipan aman), `admin.operations` (dashboard metrik, verifikasi/tolak bayar dengan masa tenggang 24 jam, check-in/checkout, tagihan, rekening, refund), dan `admin.management` (daftar penghuni, suspend user, undang admin, CMS konten, setelan properti, audit log, scheduler manual, serta ekspor **CSV, Excel `ExcelJS`, dan PDF `PDFKit`**).

---

## 4. Database PostgreSQL (`aurora_kost` — 30 Tabel)

Dibangun lewat `001_initial_schema.sql` dan `002_room_size_label.sql`. Memakai PostgreSQL agar integritas relasional terjaga lewat `FOREIGN KEY`, aturan nilai lewat `CHECK`, indeks unik parsial (misal `uq_room_images_cover WHERE is_cover = TRUE`), tipe `JSONB`, dan `ARRAY`. Ke-30 tabel terbagi dalam 8 kelompok:
1. **Properti:** `properties`, `property_operating_hours`.
2. **Pengguna & Sesi:** `users`, `user_sessions`, `auth_tokens`, `user_devices`, `policy_consents`.
3. **Kamar & Fasilitas:** `room_types`, `rooms` (memiliki `size_m2` angka & `size_label` teks), `amenities`, `room_amenities`, `room_images`, `room_price_histories`.
4. **Booking:** `bookings`, `booking_status_histories`.
5. **Keuangan:** `payment_accounts`, `rent_invoices`, `payments`, `refunds`.
6. **Laporan Fasilitas:** `reports`, `report_attachments`, `report_status_histories`.
7. **Konten:** `banners`, `news_posts`, `announcements`.
8. **Sistem & Audit:** `notifications`, `admin_audit_logs`, `export_jobs`, `scheduler_runs`, `schema_migrations`.

---

## 5. Membongkar Isi `mobile/` (Flutter & Dart)

Di Flutter, seluruh antarmuka disusun dari *Widget*: `StatelessWidget` untuk tampilan diam dan `StatefulWidget` untuk layar dinamis yang diperbarui via `setState()`. Di `main.dart`, `AuroraKostApp` membagikan status login `AuthState` ke seluruh layar melalui `AuthScope` (`InheritedNotifier`), dan `_RootShell` memakai `IndexedStack` agar tab tidak memuat ulang saat berpindah menu antara **Guest (4 tab)**, **User (6 tab)**, dan **Admin (5 tab)**.

Semua request HTTP melewati *Singleton* `ApiClient.instance` (`core/api_client.dart`) yang otomatis memilih `localhost:3000` (Web), `10.0.2.2:3000` (Emulator Android), atau `API_BASE_URL`, me-refresh token otomatis (`_tryRefresh`) saat `401`, serta mengunggah gambar via `MultipartFile.fromBytes`. Untuk menjembatani perbedaan Android vs Chrome Web tanpa bentrok `dart:io`, dipakai *Conditional Export* pada `core/network_error.dart` dan `core/file_saver.dart`.

Pada `widgets/room_photo_viewer.dart`, foto kamar ditampilkan utuh (`BoxFit.contain`) dengan `InteractiveViewer` + `TransformationController` + `ValueKey(url)`. Klik foto pada kartu kamar mana pun (`guest_home_screen`, `room_list_screen`, `admin_rooms_screen`, `room_detail_screen`) membuka layar penuh yang otomatis memuat galeri **`Depan` & `Isi Kamar`**, mendukung klik langsung untuk zoom `220%` ↔ `100%` serta tombol `-`/`+` (`50%`–`500%`). Sementara `widgets/private_image_dialog.dart` mengunduh bukti bayar privat membawa token JWT (`getBinary`). Seluruh 18 layar tersebar di `screens/public/` (5 file), `screens/user/` (8 file), dan `screens/admin/` (5 file termasuk 7 sub-menu di `admin_more_screen.dart`).

---

## 6. Docker, Skrip Otomasi (`scripts/`) & Pengujian Otomatis

`docker-compose.yml` menyatukan `aurora-kost-db` (`5433:5432` agar tidak bentrok dengan PostgreSQL bawaan Windows di port `5432`) dan `aurora-kost-api` (`3000:3000`) dengan `healthcheck` dan volume permanen.

Untuk demo laptop tanpa emulator berat, `scripts/start_demo_chrome.ps1` menyalakan Docker, menjalankan server statis dual-stack Node.js (`scripts/serve_web.mjs` di `http://localhost:8080` dengan `Cache-Control: no-store`), menutup proses Chrome demo lama, membersihkan folder cache profil sementara (`aurora_chrome_user` & `aurora_chrome_admin`), dan membuka 2 jendela Chrome berdampingan dengan `--disk-cache-size=1`. Mode demo ini bekerja penuh bahkan tanpa internet karena built dengan `--no-web-resources-cdn`. Untuk distribusi HP asli tersedia `start_tunnel_and_build_apk.ps1` (Cloudflare Quick Tunnel + build APK), serta `backup.ps1` / `restore.ps1`. Pengujian otomatis diverifikasi melalui `backend/tests/business_rules.test.ts` (6/6 lulus), `integration_postgres.test.ts`, dan `mobile/test/widget_test.dart` (3/3 lulus).

---

## 7. Referensi Makalah, Slide IMRAD & Bank Tanya-Jawab

Dalam konteks UAS Manajemen Proyek Perangkat Lunak (Kelompok 2 UBSI: Daniel, Indra, Rasya, Asmiranda, Fatikah; Sponsor Ibu Ita), proyek ini merealisasikan **MVP 27 Kebutuhan Fungsional** dalam **11 sprint** (5 Okt 2026 – 8 Jan 2027, anggaran Rp10 juta), dipresentasikan dalam 10 slide metode **IMRAD**. Jika dosen membandingkan makalah yang menyebut *Python + FastAPI (25 tabel)* dengan folder kode nyata yang memakai *Node.js + TypeScript + Fastify (30 tabel SQL)*, jelaskan bahwa makalah mencatat rancangan awal prototipe 25 tabel inti, sedangkan implementasi produksi Docker menggunakan Fastify + TypeScript agar pencetakan ekspor Excel/PDF, validasi Zod, dan deployment kontainer berjalan optimal serta menambahkan 5 tabel pendukung (`schema_migrations`, `user_sessions`, `policy_consents`, `room_price_histories`, `export_jobs`), dengan arsitektur dan 27 fitur MVP yang sama persis.
