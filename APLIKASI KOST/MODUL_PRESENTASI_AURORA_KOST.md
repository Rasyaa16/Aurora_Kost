# Modul Materi & Panduan Presentasi: Aurora Kost (PRD v1.2)

Dokumen ini disusun sebagai **bahan belajar dan pegangan presentasi** untuk memahami seluruh isi folder `APLIKASI KOST` — mulai dari latar belakang PRD, alasan pemilihan *tech stack*, cara membangun sistem dari nol, hubungan antar-file antara **Flutter (Mobile)**, **Node.js/Fastify (Backend API)**, **PostgreSQL (Database)**, dan **Docker**, hingga daftar **Tanya-Jawab (Q&A)** yang siap dipakai saat diuji dosen.

---

## BAB 1. Gambaran Besar Sistem & Aturan Bisnis

Aplikasi **Aurora Kost** dibangun mengacu pada [PRD Kost Management Booking System v1.2.pdf](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/PRD%20Kost%20Management%20Booking%20System%20v1.2.pdf) dengan cakupan **fitur wajib MVP (P0)** dan **kelengkapan operasional (P1)**.

### 1.1 Masalah yang Diselesaikan
Pada pengelolaan kost manual, informasi ketersediaan kamar sering tidak sinkron, dua calon penghuni bisa memesan kamar yang sama secara bersamaan (*double booking*), bukti transfer tersebar di chat, dan tagihan bulanan serta komplain fasilitas tidak tercatat dengan jejak status yang jelas.

### 1.2 Tiga Aktor dalam Satu Aplikasi Mobile
Satu aplikasi Flutter digunakan bersama oleh 3 peran (*multi-role*), di mana menu dan hak aksesnya ditentukan oleh **server** berdasarkan role & status akun:
1. **Guest (Pengunjung tanpa login)**: Melihat beranda publik, daftar kamar, pencarian, filter gabungan, detail kamar, informasi properti, pengumuman publik, dan berita. Tidak bisa melihat data penghuni lain atau transaksi.
2. **User / Penghuni (Akun terdaftar)**:
   - **Sebelum check-in**: Melakukan booking kamar, memantau *countdown* tenggat pembayaran, mengunggah bukti transfer *booking fee* dan sewa bulan pertama, atau membatalkan booking.
   - **Setelah Admin melakukan check-in (`OCCUPIED`)**: Status operasional menjadi **Penghuni**, sehingga bisa melihat menu **Kamar Saya**, membayar tagihan bulanan lanjutan, membuat laporan kerusakan fasilitas dengan foto, dan memantau status *refund*.
3. **Admin / Pengelola**: Mengelola inventaris kamar/tipe/fasilitas/foto, memverifikasi/menolak bukti transfer secara privat, memproses check-in & checkout, mengelola refund, menindaklanjuti laporan fasilitas, mengatur konten & kebijakan properti, mengekspor laporan (CSV/XLSX/PDF), serta memantau *audit log*.

### 1.3 Aturan Bisnis Kunci (PRD Bagian 11)
- **Anti Double Booking (`BR-BOOK-03`, `BR-BOOK-04`)**: Satu kamar hanya boleh memiliki maksimal **1 booking aktif**, dan satu User pada MVP hanya boleh memiliki maksimal **1 booking aktif**.
- **Booking Fee Terpisah (`BR-PAY-02`, `BR-PAY-03`)**: Booking fee **tidak mengurangi** biaya sewa bulan pertama. Fungsinya mengunci kamar sementara. Jika kamar memiliki `booking_fee = 0`, alur otomatis melompat ke tahap pembayaran sewa bulan pertama (`WAITING_FIRST_MONTH_RENT`).
- **Snapshot Harga & Aturan (`BR-BOOK-05`)**: Saat booking dibuat, harga sewa, booking fee, jatuh tempo, dan aturan disimpan sebagai *snapshot* di tabel `bookings`, sehingga perubahan harga kamar di masa depan tidak mengubah transaksi yang sedang berjalan.
- **Pembayaran Bertahap & Penahanan Timer (`ACC-PAY-03`)**: Ketika bukti transfer dikirim (`PENDING`), timer kedaluwarsa booking **ditahan** agar booking tidak otomatis hangus selama Admin memeriksa bukti. Jika ditolak, User mendapat masa tenggang (*grace period* default 24 jam).
- **Pembayaran Tagihan Berurutan (`ACC-INV-02`)**: Saat check-in, sistem otomatis menerbitkan tagihan bulan ke-2 hingga akhir masa sewa (`duration_months` 1–24 bulan). User wajib melunasi tagihan paling lama yang belum lunas terlebih dahulu.

---

## BAB 2. Alasan Pemilihan Tech Stack (Bekal Menjawab Pertanyaan Dosen)

| Lapisan | Teknologi yang Dipakai | Alasan Teknis & Keunggulan untuk Kasus Aurora Kost |
|---|---|---|
| **Mobile App** | **Flutter (Dart)** + Material 3 + `http` + `flutter_secure_storage` | 1) Sesuai spesifikasi target PRD v1.2 untuk Android MVP (`minSdk 26` / Android 8.0).<br>2) Satu *codebase* mampu merender tampilan berbeda untuk Guest, User, dan Admin secara responsif.<br>3) Menggunakan *state management* bawaan Flutter (`ChangeNotifier` + `InheritedNotifier` di `auth_state.dart`) dan library ringan (`http` alih-alih framework berat), sehingga APK rilis sangat ringan (**19.2 MB** untuk `arm64-v8a` dengan `--split-per-abi`). |
| **Backend REST API** | **Node.js (v22/26) + TypeScript + Fastify + Zod** | 1) **Fastify** memiliki *overhead* sangat rendah dan performa I/O non-blocking tinggi sehingga aplikasi mobile terasa cepat.<br>2) **TypeScript + Zod** menjamin validasi tipe data request/response yang ketat dan konsisten dengan kontrak JSON `{ data, meta }` / `{ error, meta }`.<br>3) Sengaja menggunakan driver SQL langsung (**`pg`**) tanpa ORM berat seperti Prisma/TypeORM agar transaksi krusial seperti `SELECT ... FOR UPDATE` untuk mengunci baris kamar saat booking bersamaan dapat dikontrol secara presisi. |
| **Database** | **PostgreSQL 16** | 1) Mendukung tipe data keuangan **`NUMERIC(14,2)`** (menghindari kesalahan pembulatan angka *floating-point* pada uang).<br>2) Mendukung **`TIMESTAMPTZ`** agar zona waktu operasional `Asia/Jakarta` akurat.<br>3) Mendukung **Partial Unique Index** (`WHERE status IN (...)`) yang memaksa aturan *"1 kamar hanya 1 booking aktif"* langsung di level mesin database, bukan sekadar di kode aplikasi.<br>4) Mendukung **`JSONB`** untuk menyimpan *old/new value* pada `admin_audit_logs` dan *snapshot* rekening bank. |
| **Keamanan & Penyimpanan** | **Crypto `scrypt`**, **JWT + Refresh Token**, **Magic-Byte File Check** | 1) Password di-hash dengan algoritma **`scrypt`** (bawaan `node:crypto` + garam acak per user) dan diverifikasi dengan `timingSafeEqual` untuk mencegah *timing attack*.<br>2) *Access token* berumur pendek (15 menit) disimpan aman di `FlutterSecureStorage`, disertai *refresh token* yang dicatat di tabel `user_sessions` sehingga Admin atau User bisa mencabut sesi dari semua perangkat.<br>3) Upload gambar tidak mempercayai ekstensi `.jpg`/`.png` dari nama file, melainkan membaca **magic bytes** isi file biner (maks. 5 MB) dan menyimpan bukti transfer di folder `private/` yang hanya bisa diakses via endpoint berotorisasi. |
| **Infrastruktur & DevOps** | **Docker & Docker Compose** + **Cloudflare Tunnel** | 1) `docker-compose.yml` menyatukan PostgreSQL 16 dan Backend API dalam jaringan terisolasi lengkap dengan `healthcheck`, migrasi otomatis, dan skrip `backup.ps1` / `restore.ps1`.<br>2) Saat demo dari laptop ke HP di luar jaringan lokal, Cloudflare Tunnel (mode `--protocol http2`) atau SSH tunnel port 443 memungkinkan koneksi HTTPS publik tanpa menyewa VPS terlebih dahulu. |

---

## BAB 3. Arsitektur & Peta Hubungan Antar File di Folder `APLIKASI KOST`

### 3.1 Diagram Alur Sistem Secara Keseluruhan

```mermaid
flowchart TD
    UserApp["Aplikasi Android Flutter\n(Guest / User / Admin)"] -->|HTTPS + JSON / Multipart| ApiGw["Fastify REST API (/api/v1)\nbackend/src/app.ts"]
    ApiGw --> AuthMw["Middleware Auth & Role\nbackend/src/middleware/auth.ts"]
    AuthMw --> Modules["12 Modul Route & Aturan Bisnis\nbackend/src/modules/*"]
    Modules --> Services["Audit Log & Notification Engine\nbackend/src/services/*"]
    Modules --> Pool["PostgreSQL Pool & Transaksi\nbackend/src/db/pool.ts"]
    Scheduler["Background Scheduler (Cron/Interval)\nbackend/src/jobs/scheduler.ts"] --> Pool
    Scheduler --> Services
    Pool --> DB[("PostgreSQL 16\n29 Tabel + Partial Unique Index")]
    Modules --> Storage["File Storage Lokal\npublic/ (Kamar & Banner) vs private/ (Bukti & Ekspor)"]
```

### 3.2 Diagram Siklus Status Booking & Kamar

```mermaid
stateDiagram-v2
    [*] --> WAITING_BOOKING_FEE: Booking dibuat (fee > 0) / Kamar = RESERVED
    [*] --> WAITING_FIRST_MONTH_RENT: Booking dibuat (fee = 0) / Kamar = RESERVED
    WAITING_BOOKING_FEE --> WAITING_FIRST_MONTH_RENT: Admin verifikasi Booking Fee
    WAITING_BOOKING_FEE --> EXPIRED: Lewat deadline tanpa pending / Kamar = AVAILABLE
    WAITING_BOOKING_FEE --> CANCELLED: Dibatalkan / Kamar = AVAILABLE
    WAITING_FIRST_MONTH_RENT --> READY_TO_CHECK_IN: Admin verifikasi Sewa Bulan 1
    WAITING_FIRST_MONTH_RENT --> EXPIRED: Lewat deadline -> auto buat Refund Record
    WAITING_FIRST_MONTH_RENT --> CANCELLED: Dibatalkan / Kamar = AVAILABLE
    READY_TO_CHECK_IN --> OCCUPIED: Admin Check-in -> Terbitkan Invoice Bulan 2..N / Kamar = OCCUPIED
    OCCUPIED --> COMPLETED: Admin Checkout / Kamar = AVAILABLE
```

---

### 3.3 Penjelasan Lengkap Isi Folder `backend/`

#### A. Inti Aplikasi & Konfigurasi
- [backend/package.json](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/package.json) & [backend/tsconfig.json](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/tsconfig.json): Daftar dependensi Node.js (Fastify, `pg`, `zod`, `jsonwebtoken`, `exceljs`, `pdfkit`) serta konfigurasi TypeScript mode ketat (`strict: true`, ESM `NodeNext`).
- [backend/Dockerfile](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/Dockerfile): Resep *multi-stage build* Docker agar image produksi hanya berisi hasil kompilasi `dist/` dan dependensi produksi.
- [backend/src/config/env.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/config/env.ts): Membaca variabel lingkungan (`PORT`, `DATABASE_URL`, `JWT_ACCESS_SECRET`, `STORAGE_DIR`, dll.).
- [backend/src/server.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/server.ts): Titik masuk (*entrypoint*) server. Tugasnya berurutan: jalankan migrasi SQL → jalankan seed data awal → bangun aplikasi Fastify → nyalakan *scheduler* → dengarkan port `3000`.
- [backend/src/app.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/app.ts): Merakit Fastify dengan plugin CORS, *rate limiting*, *multipart upload* (batas 5 MB), *static server* **khusus folder `storage/public/`** (file privat tidak pernah dibuka statis), *error handler* terstruktur sesuai PRD Bagian 18.4, dan mendaftarkan semua rute di bawah prefix `/api/v1`.

#### B. Lapisan Database (`backend/src/db/`)
- [001_initial_schema.sql](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/db/migrations/001_initial_schema.sql): Mendefinisikan **29 tabel** beserta relasi *foreign key*, *check constraint*, dan *partial unique index*:
  - *Properti*: `properties`, `property_operating_hours`
  - *Akun & Keamanan*: `users`, `user_sessions`, `auth_tokens`, `user_devices`, `policy_consents`
  - *Kamar*: `room_types`, `rooms`, `amenities`, `room_amenities`, `room_images`, `room_price_histories`
  - *Booking*: `bookings`, `booking_status_histories`
  - *Keuangan*: `payment_accounts`, `rent_invoices`, `payments`, `refunds`
  - *Operasional & Konten*: `reports`, `report_attachments`, `report_status_histories`, `banners`, `news_posts`, `announcements`
  - *Sistem*: `notifications`, `admin_audit_logs`, `export_jobs`, `scheduler_runs`, `schema_migrations`
- [pool.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/db/pool.ts): Mengelola koneksi `pg.Pool` dan menyediakan fungsi pembungkus `withTransaction(...)` (`BEGIN` → eksekusi → `COMMIT`, atau otomatis `ROLLBACK` bila ada error).
- [migrate.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/db/migrate.ts): Menjalankan file SQL migrasi secara berurutan dan mencatatnya di tabel `schema_migrations` agar tidak dijalankan dua kali.
- [seed.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/db/seed.ts): Mengisi data awal **Aurora Kost** secara idempoten (jika properti sudah ada, tidak menimpa data): 1 profil properti, 7 jam operasional, 3 akun demo (`admin@aurorakost.id`, `raka@aurorakost.id`, `nadia@aurorakost.id`), 3 tipe kamar, 10 fasilitas, 6 kamar (`A-101` s/d `B-203`), 2 rekening bank, contoh booking aktif penghuni Raka beserta 5 tagihan bulanan & 1 laporan AC, serta aset gambar PNG lokal yang digenerate langsung lewat modul `zlib` Node.js.

#### C. Middleware, Services, Utils, & Scheduler
- [middleware/auth.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/middleware/auth.ts): Berisi `optionalAuth` (untuk konten publik yang menyesuaikan status penghuni), `requireAuth` (memvalidasi JWT + mengecek apakah `user_sessions` belum dicabut/revoked), `requireActiveAccount` (memblokir akun `SUSPENDED`/`INACTIVE`), `requireUser`, dan `requireAdmin`.
- [services/audit.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/services/audit.ts): Fungsi `recordAdminAudit()` untuk mencatat aksi sensitif Admin (perubahan harga, verifikasi pembayaran, refund, status user, ekspor) ke tabel `admin_audit_logs`.
- [services/notifications.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/services/notifications.ts): Fungsi `createNotification()` dan `notifyAllAdmins()` dengan `idempotency_key` agar notifikasi ganda tidak terjadi.
- [utils/crypto.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/utils/crypto.ts): Hash password `scrypt`, SHA-256 untuk token reset/OTP, pembangkit kode bisnis (`AUR-...`, `REP-...`), dan penandatanganan JWT.
- [utils/date.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/utils/date.ts): Logika tanggal berbasis `Asia/Jakarta`, termasuk *end-of-month clamping* (`addMonthsClamped` & `computeMonthlyInvoiceDates`, misal tanggal jatuh tempo `31` otomatis menjadi `28`/`29` di bulan Februari sesuai skenario `TC-29`).
- [utils/fileSecurity.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/utils/fileSecurity.ts): Membaca *magic bytes* header biner file (`FF D8 FF` untuk JPEG, `89 50 4E 47` untuk PNG, `RIFF...WEBP` untuk WEBP), menolak file > 5 MB atau file palsu, dan menamai ulang file dengan UUID acak.
- [utils/response.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/utils/response.ts): Kelas `AppError` dan helper `sendSuccess` / `sendError` agar format JSON seragam (`data`/`error` + `meta.request_id`).
- [jobs/scheduler.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/jobs/scheduler.ts): Menjalankan 3 pekerjaan latar belakang:
  1. `runBookingExpiryJob()` (tiap 60 detik): Meng-expire booking melewati `reserved_until` yang tidak punya pembayaran `PENDING`, melepaskan kamar ke `AVAILABLE`, dan otomatis membuat record `refunds` jika *booking fee* sempat `VERIFIED`.
  2. `runInvoiceRemindersJob()` (tiap 30 menit): Mengirim pengingat tagihan H-7, H-1, hari-H, dan *overdue* H+1/3/7 secara idempoten.
  3. `runMaintenanceJobs()`: Membersihkan token kedaluwarsa dan mempublikasikan berita/banner terjadwal.

#### D. 12 Modul Route API (`backend/src/modules/`)
- [auth.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/auth/auth.routes.ts): Registrasi (selalu role `USER`), login, refresh token, logout, logout semua perangkat, verifikasi email, lupa & reset password.
- [users.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/users/users.routes.ts): Profil saya, avatar, dashboard User (`/users/me/dashboard`), ganti password, OTP HP, riwayat aktivitas pribadi, penonaktifan akun, dan registrasi token perangkat.
- [public.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/public/public.routes.ts): Profil properti, jam operasional, pencarian & multi-filter kamar, detail kamar publik, fasilitas, tipe kamar, banner, berita, dan pengumuman terfilter audiens.
- [bookings.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/bookings/bookings.routes.ts): Pembuatan booking atomik (`SELECT ... FOR UPDATE` + `Idempotency-Key`), daftar/detail booking, histori status, dan pembatalan booking.
- [payments.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/payments/payments.routes.ts): Rekening aktif, unggah bukti bayar booking/sewa awal (menahan deadline timer), unggah bukti bayar invoice bulanan (wajib melunasi invoice tertua lebih dulu), serta endpoint privat `/payments/:id/proof` yang mengecek kepemilikan.
- [invoices.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/invoices/invoices.routes.ts): Daftar invoice dengan status turunan (`UNPAID`, `PAYMENT_PENDING`, `OVERDUE`, `PAID`) dan penanda `is_oldest_unpaid`.
- [refunds.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/refunds/refunds.routes.ts): Pengajuan refund oleh User, cek batas maksimum dana yang bisa di-refund, dan pembaruan rekening penerima refund.
- [reports.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/reports/reports.routes.ts): Pembuatan laporan fasilitas dengan lampiran hingga 3 foto privat (dibatasi untuk penghuni aktif/aturan area umum) + pelacakan tindak lanjut.
- [notifications.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/notifications/notifications.routes.ts): Daftar notifikasi, hitung belum dibaca, tandai dibaca satu/semua.
- [admin.rooms.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/admin/admin.rooms.routes.ts): CRUD kamar (melarang ubah paksa kamar `RESERVED`/`OCCUPIED`, mengarsipkan kamar yang punya histori, mencatat `room_price_histories`), kelola foto sampul/urutan, master tipe kamar & fasilitas.
- [admin.operations.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/admin/admin.operations.routes.ts): Dashboard metrik 6 kelompok, check-in (menerbitkan invoice bulan 2..N), checkout, verifikasi/tolak pembayaran (+ masa tenggang 24 jam), kelola rekening, proses/approve/fail refund, serta antrean & penugasan laporan fasilitas.
- [admin.management.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/admin/admin.management.routes.ts): Manajemen penghuni & akun User (`ACTIVE`/`SUSPENDED`/`INACTIVE`), provisioning Admin baru, CRUD banner/berita/pengumuman, pengaturan properti & jam operasional, audit log, laporan okupansi/keuangan/penghuni, ekspor file **CSV/XLSX/PDF**, dan monitor scheduler.

---

### 3.4 Penjelasan Lengkap Isi Folder `mobile/lib/` (Aplikasi Flutter)

#### A. Inti & Infrastruktur Aplikasi (`mobile/lib/core/` & `widgets/`)
- [main.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/main.dart): Menginisialisasi format tanggal Indonesia (`id_ID`), membungkus aplikasi dengan `AuthScope`, dan mengatur `_RootShell` yang otomatis menampilkan navigasi berbeda untuk **Guest (4 tab)**, **User/Penghuni (6 tab)**, atau **Admin (5 tab)**. Juga menangani pengalihan otomatis kembali ke kamar yang ingin dibooking setelah Guest selesai login.
- [core/api_client.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/core/api_client.dart): Klien HTTP tunggal untuk seluruh aplikasi. Menangani penyisipan JWT otomatis, *auto-refresh token* saat `401`, pemanggilan *endpoint* gambar privat terotorisasi (`getBinary`), pengunggahan *multipart*, pembacaan `--dart-define=API_BASE_URL` saat build APK, serta pembedaan error `OFFLINE` / `TIMEOUT` / `SESSION_EXPIRED`.
- [core/auth_state.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/core/auth_state.dart): Menyimpan status login user saat ini (`isGuest`, `isLoggedIn`, `isAdmin`), jumlah notifikasi belum dibaca, serta memulihkan sesi dari penyimpanan aman perangkat saat aplikasi dibuka.
- [core/theme.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/core/theme.dart) & [core/formatters.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/core/formatters.dart): Tema Material 3 Aurora Kost serta pemformat angka Rupiah (`Rp1.500.000`) dan waktu WIB.
- [widgets/state_views.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/widgets/state_views.dart): Menyediakan seluruh *state* wajib PRD Bagian 14.2 (`LoadingStateView`, `EmptyStateView`, `ErrorStateView`), lencana status aksesibel dengan ikon + teks (`StatusBadge`), dialog konfirmasi pindah aplikasi eksternal (`ExternalContactLauncher`), dan `ServerCountdownText` yang menghitung mundur per detik berdasarkan waktu deadline dari server (tanpa memutus status kedaluwarsa secara lokal).
- [widgets/private_image_dialog.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/widgets/private_image_dialog.dart): Menampilkan gambar bukti pembayaran atau lampiran laporan yang diunduh dengan header JWT Bearer.

#### B. Layar Publik & Auth (`mobile/lib/screens/public/`)
- [guest_home_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/public/guest_home_screen.dart): Beranda publik dengan hero properti, banner, pengumuman, kamar unggulan, kamar baru tersedia, dan berita.
- [room_list_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/public/room_list_screen.dart) & [room_detail_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/public/room_detail_screen.dart): Pencarian, filter multi-kriteria, pengurutan, galeri kamar, transparansi biaya terpisah, kebijakan, dan tombol booking.
- [property_info_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/public/property_info_screen.dart) & [auth_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/public/auth_screen.dart): Info kost, FAQ, kontak eksternal, serta layar Login/Daftar/Lupa Password/Reset Password + chip akun demo + pengaturan URL Server API.

#### C. Layar User / Penghuni (`mobile/lib/screens/user/`)
- [user_home_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/user_home_screen.dart): Dashboard User (kartu *Kamar Saya* bila sudah check-in atau status booking aktif, ringkasan tagihan, laporan, notifikasi, pengumuman penghuni).
- [booking_create_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/booking_create_screen.dart), [booking_list_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/booking_list_screen.dart), & [booking_detail_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/booking_detail_screen.dart): Form booking (tanggal, slider durasi 1–24 bulan, rincian biaya, persetujuan kebijakan, konfirmasi), unggah bukti bayar dengan preview gambar, pembatalan, dan info refund.
- [invoices_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/invoices_screen.dart), [reports_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/reports_screen.dart), [notifications_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/notifications_screen.dart), & [profile_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/user/profile_screen.dart).

#### D. Layar Admin (`mobile/lib/screens/admin/`)
- [admin_dashboard_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/admin/admin_dashboard_screen.dart), [admin_rooms_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/admin/admin_rooms_screen.dart), [admin_bookings_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/admin/admin_bookings_screen.dart), [admin_payments_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/admin/admin_payments_screen.dart), dan [admin_more_screen.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/screens/admin/admin_more_screen.dart) (Penghuni & Akun, Laporan Fasilitas, Konten, Laporan & Ekspor CSV/XLSX/PDF, Pengaturan Properti, Audit Log).

#### E. Skrip Operasional & Pengujian
- [docker-compose.yml](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/docker-compose.yml): Menjalankan PostgreSQL 16 (port host `5433:5432` agar tidak bentrok dengan DB lain) + Backend (`3000:3000`).
- [scripts/backup.ps1](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/scripts/backup.ps1), [scripts/restore.ps1](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/scripts/restore.ps1), dan [scripts/start_tunnel_and_build_apk.ps1](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/scripts/start_tunnel_and_build_apk.ps1).
- Pengujian otomatis: [business_rules.test.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/tests/business_rules.test.ts), [integration_postgres.test.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/tests/integration_postgres.test.ts), dan [widget_test.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/test/widget_test.dart).

---

## BAB 4. Cara Membangun Sistem Ini dari Nol (Metodologi Pengembangan)

Jika dosen bertanya *"Bagaimana langkah kamu membangun aplikasi ini dari nol?"*, jelaskan 6 tahap terstruktur berikut:

1. **Tahap 1 — Analisis Kebutuhan & Baseline Bisnis (PRD v1.2)**:
   Memetakan 3 aktor (`Guest`, `User`, `Admin`), matriks hak akses, daftar fitur P0 & P1, serta mengunci aturan finansial (booking fee terpisah, denda default nonaktif, tenggat waktu 24 jam & 3 hari).
2. **Tahap 2 — Perancangan Database Relasional & Constraint**:
   Menyusun ERD menjadi 29 tabel di [001_initial_schema.sql](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/db/migrations/001_initial_schema.sql). Fokus utama adalah integritas data: mencegah *double booking* di level DB dengan partial unique index, memisahkan tabel transaksi (`payments`), tagihan (`rent_invoices`), dan `refunds`, serta membuat tabel histori (`booking_status_histories`, `room_price_histories`, `admin_audit_logs`).
3. **Tahap 3 — Implementasi REST API, Keamanan, & Scheduler**:
   Membangun Fastify API `/api/v1` sesuai kontrak [openapi.json](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/docs/openapi.json), menerapkan *row-level locking* (`SELECT ... FOR UPDATE`), validasi biner file bukti transfer, *rate limiting*, dan *background scheduler* untuk otomasi expiry & pengingat tagihan.
4. **Tahap 4 — Implementasi Aplikasi Mobile Flutter Multi-Role**:
   Mendesain satu aplikasi Flutter yang beradaptasi terhadap role akun, memastikan setiap halaman menangani seluruh *UI states* (loading, empty, error, offline, unauthorized, validasi form), serta menyinkronkan *countdown* langsung dengan timestamp server.
5. **Tahap 5 — Pengujian Berlapis & Perbaikan Bug Nyata**:
   - Menjalankan **unit test** aturan bisnis (6 test lulus: perhitungan tanggal kabisat & akhir bulan `TC-29`, validasi *magic bytes* & batas 5 MB `BR-PAY-06`, hash `scrypt`, JWT, status invoice).
   - Menjalankan **integration test** langsung ke PostgreSQL (termasuk simulasi *race condition* 2 user membooking kamar yang sama secara bersamaan -> tepat 1 sukses `201` dan 1 ditolak `409`).
   - Menjalankan **`flutter analyze`** (0 issue) dan **`flutter test`** (2/2 lulus).
   - Dari pengujian langsung di HP, ditemukan dan diperbaiki bug parameter SQL PostgreSQL (`42P18` pada kamar booking fee Rp0 dan `42P08` pada `CASE WHEN` update status laporan) serta penyesuaian protokol tunnel `--protocol http2`.
6. **Tahap 6 — Kontainerisasi & Distribusi APK**:
   Membungkus backend + database dengan Docker Compose dan membuild APK Android rilis yang ramping (`--split-per-abi`, **19.2 MB**).

---

## BAB 5. Simulasi Tanya-Jawab (Q&A) dengan Dosen Penguji

**1. Bagaimana cara aplikasi mencegah 2 orang membooking kamar yang sama di detik yang bersamaan (*race condition*)?**
> **Jawaban:** Kami menggunakan pertahanan berlapis di level transaksi dan database (lihat [bookings.routes.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/modules/bookings/bookings.routes.ts) dan [001_initial_schema.sql](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/db/migrations/001_initial_schema.sql)):
> 1) Request booking dibungkus `withTransaction` (`BEGIN...COMMIT`).
> 2) Baris kamar dikunci secara atomik dengan **`SELECT ... FROM rooms ... FOR UPDATE OF r`**, sehingga request kedua harus menunggu request pertama selesai.
> 3) Database memiliki **Partial Unique Index** `uq_bookings_active_room` pada kolom `room_id` untuk status aktif. Ini sudah diuji di `integration_postgres.test.ts` dengan `Promise.all` dua request bersamaan: hasilnya pasti 1 berhasil (`201`) dan 1 ditolak (`409 ROOM_NOT_AVAILABLE`).

**2. Kenapa tidak pakai ORM seperti Prisma atau Sequelize? Kenapa menulis SQL langsung dengan `pg`?**
> **Jawaban:** Karena untuk sistem booking & keuangan, kita membutuhkan kontrol penuh atas fitur spesifik PostgreSQL seperti `SELECT ... FOR UPDATE OF r`, *partial unique index*, dan *upsert* `ON CONFLICT ... DO NOTHING` untuk idempotensi notifikasi. Driver `pg` langsung juga membuat Docker image backend jauh lebih ringan dan cepat tanpa layer generate ORM.

**3. Bagaimana keamanan penyimpanan password, token, dan bukti transfer?**
> **Jawaban:**
> - **Password**: Di-hash dengan `scrypt` + *salt* acak 16-byte per akun (`crypto.scryptSync`) dan diverifikasi dengan `crypto.timingSafeEqual`.
> - **Token**: Access token JWT berumur pendek (15 menit), sedangkan refresh token disimpan dalam bentuk hash SHA-256 di tabel `user_sessions` agar bisa dicabut kapan saja (*logout* atau *logout semua perangkat*). Di HP, token disimpan di `FlutterSecureStorage`.
> - **Bukti Transfer**: Tidak pernah disimpan di folder publik. Saat diunggah, server mengecek **magic bytes** biner (bukan hanya ekstensi `.jpg`/`.png`) dan batas 5 MB, menyimpannya di folder `private/proofs/`, dan hanya menyalurkannya lewat endpoint `/api/v1/payments/:id/proof` setelah memvalidasi bahwa peminta adalah pemilik transaksi atau Admin.

**4. Apa yang terjadi jika harga kamar diubah Admin saat ada penghuni yang sudah booking?**
> **Jawaban:** Transaksi lama tidak terpengaruh. Saat booking dibuat, sistem menyimpan *snapshot* (`monthly_price_snapshot`, `booking_fee_snapshot`, `house_rules_snapshot`) di tabel `bookings`. Perubahan harga oleh Admin hanya berlaku untuk booking baru, dan setiap perubahan dicatat ke tabel `room_price_histories` beserta alasan dan pelaku perubahannya.

**5. Bagaimana jika User sudah membayar booking fee, lalu lupa membayar sewa bulan pertama sampai melewati batas waktu?**
> **Jawaban:** *Background scheduler* (`runBookingExpiryJob` di [scheduler.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/jobs/scheduler.ts)) berjalan berkala memeriksa booking yang melewati `reserved_until` dengan `has_pending_payment = FALSE`. Status booking diubah menjadi `EXPIRED`, kamar dikembalikan menjadi `AVAILABLE`, dan karena `BOOKING_FEE` sudah berstatus `VERIFIED`, sistem secara idempoten otomatis membuat record baru pada tabel `refunds` agar Admin memproses pengembalian dana manual.

**6. Bagaimana jika penghuni check-in di tanggal 31 atau tanggal jatuh tempo diset tanggal 31, sedangkan bulan Februari hanya sampai tanggal 28/29?**
> **Jawaban:** Di [date.ts](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/backend/src/utils/date.ts), fungsi `addMonthsClamped()` dan `computeMonthlyInvoiceDates()` melakukan *clamping* ke hari terakhir di bulan tersebut (misal tanggal 31 pada Februari otomatis menjadi 28, atau 29 pada tahun kabisat). Aturan ini sudah diuji di `business_rules.test.ts` (`TC-29`).

**7. Bagaimana cara menghitung countdown pembayaran di HP agar pengguna tidak bisa memanipulasi jam HP?**
> **Jawaban:** Countdown di Flutter (`ServerCountdownText` di [state_views.dart](file:///c:/Users/elhas/T_Materi%20KULIAH/APLIKASI%20KOST/mobile/lib/widgets/state_views.dart)) hanya memformat tampilan sisa waktu berdasarkan `reserved_until` yang dikirim server, dan **tidak pernah** mengubah status booking menjadi `EXPIRED` dari sisi HP. Penentuan status `EXPIRED` mutlak dikerjakan oleh server.

**8. Kenapa pakai Docker Compose? Apa keuntungannya?**
> **Jawaban:** Dengan Docker Compose, database PostgreSQL 16 dan Backend API berjalan terisolasi dengan konfigurasi yang identik di laptop mana pun, tanpa mengotori sistem operasi host, terhindar dari bentrok versi Node.js/PostgreSQL, dan otomatis menjalankan migrasi serta *seed* saat pertama kali dinyalakan.

---

## BAB 6. Skenario Demo Presentasi Cepat (5 Menit)

Urutan demo terbaik di hadapan dosen untuk memperlihatkan keterhubungan seluruh modul:
1. **Mode Guest**: Buka aplikasi → tunjukkan Beranda, Banner, Filter Kamar, dan buka detail kamar → coba klik **Booking Sekarang** untuk menunjukkan aplikasi meminta login lalu mengembalikan pengguna ke kamar tersebut.
2. **Mode User (Nadia)**: Login dengan chip cepat `nadia@aurorakost.id` → buat booking kamar (tunjukkan transparansi Booking Fee terpisah dari Sewa Bulan 1 dan *countdown* berjalan) → unggah foto bukti transfer (tunjukkan validasi preview & *countdown* otomatis tertahan selama menunggu verifikasi).
3. **Mode Admin**: Login dengan chip cepat `admin@aurorakost.id` → tunjukkan Dashboard Metrik → buka **Bayar** → buka **Lihat Bukti** (tunjukkan file privat terotorisasi) → **Verifikasi** → lakukan verifikasi sewa bulan ke-1 → buka tab **Booking** → klik **Check-in** (tunjukkan tagihan bulan ke-2 s/d selesai langsung terbuat otomatis).
4. **Mode Penghuni Aktif (Raka)**: Login `raka@aurorakost.id` → tunjukkan kartu **Kamar Saya** muncul, coba bayar tagihan bukan yang tertua untuk menunjukkan sistem menolak (*harus melunasi tagihan tertua*), dan buat/pantau **Laporan Fasilitas**.
5. **Kembali ke Admin**: Tindak lanjuti laporan fasilitas, buka **Ekspor CSV/XLSX/PDF**, dan perlihatkan **Audit Log** yang mencatat seluruh aksi sensitif secara kronologis.
