# Aurora Kost — Kost Management & Booking System (PRD v1.2)

Aplikasi mobile **Aurora Kost** (Flutter / Dart) beserta **REST API Backend** (Node.js + TypeScript + Fastify) dan **Database PostgreSQL** yang dibangun mengikuti baseline **PRD Kost Management & Booking System v1.2** (fitur P0 MVP + fitur operasional P1).

---

## Arsitektur Sistem

```
APLIKASI KOST/
├── backend/                  # REST API (/api/v1), Business Rules, Scheduler, Export
│   ├── src/
│   │   ├── app.ts            # Fastify app, CORS, rate limit, private/public storage, error handler
│   │   ├── server.ts         # Entrypoint + auto-migrate + seed + scheduler
│   │   ├── config/env.ts     # Konfigurasi environment (Asia/Jakarta, JWT, storage)
│   │   ├── db/
│   │   │   ├── migrations/001_initial_schema.sql  # 29 tabel + partial unique index & constraints
│   │   │   ├── migrate.ts    # Migration runner
│   │   │   ├── pool.ts       # PostgreSQL connection pool & transaction helper
│   │   │   └── seed.ts       # Seed data Aurora Kost (kamar, tipe, fasilitas, rekening, akun)
│   │   ├── jobs/scheduler.ts # Booking expiry + auto-refund, invoice reminders, token cleanup
│   │   ├── middleware/auth.ts# JWT bearer, session check, role & account status guard
│   │   ├── modules/          # auth, users, public, bookings, payments, invoices, refunds, reports, notifications, admin
│   │   ├── services/         # audit log & idempotent notification engine
│   │   ├── utils/            # scrypt password hash, file magic-byte validator, WIB date clamping
│   │   └── docs/openapi.json # Kontrak OpenAPI 3.0 (/api/v1)
│   └── tests/                # Unit tests aturan bisnis & integration test PostgreSQL
├── mobile/                   # Aplikasi Android Flutter multi-role (Guest, User/Penghuni, Admin)
│   └── lib/
│       ├── main.dart         # Multi-role shell & post-login booking redirect
│       ├── core/             # Theme, Formatters (IDR & WIB), ApiClient (auto-refresh JWT), AuthState
│       ├── widgets/          # State views (loading/empty/error/offline), ServerCountdown, PrivateImageDialog
│       └── screens/
│           ├── public/       # GuestHome, RoomList (search/filter/sort), RoomDetail, PropertyInfo, Auth
│           ├── user/         # UserHome, BookingCreate, BookingList/Detail, Invoices, Reports, Notifications, Profile
│           └── admin/        # AdminDashboard, AdminRooms, AdminBookings, AdminPayments, AdminMore (Tenants/Reports/Content/Export/Settings/Audit)
├── scripts/
│   ├── backup.ps1            # Backup PostgreSQL dump + file storage zip
│   └── restore.ps1           # Restore database + file storage
└── docker-compose.yml        # PostgreSQL 16 + Backend container
```

---

## Akun Demo (Hasil Seed Otomatis)

| Role | Email | Password | Keterangan |
|---|---|---|---|
| **Admin / Pengelola** | `admin@aurorakost.id` | `AdminAurora123!` | Mengelola kamar, verifikasi bayar, check-in/out, refund, laporan, audit |
| **User (Penghuni Aktif)** | `raka@aurorakost.id` | `Penghuni123!` | Menghuni kamar `B-202`, memiliki 5 invoice bulanan & 1 laporan fasilitas |
| **User (Calon Penghuni)** | `nadia@aurorakost.id` | `UserAurora123!` | Akun aktif siap melakukan booking kamar |

---

## Cara Menjalankan Backend & PostgreSQL

### Opsi 1: Menggunakan Docker Compose (Direkomendasikan)
Pastikan **Docker Desktop** sudah berjalan, lalu jalankan:
```powershell
docker compose up -d --build
```
API tersedia di `http://localhost:3000/api/v1` dan healthcheck di `http://localhost:3000/health`.

### Opsi 2: Menjalankan Backend Secara Lokal (Node.js + PostgreSQL Lokal)
1. Pastikan PostgreSQL 16 berjalan dengan database `aurora_kost`.
2. Salin konfigurasi environment:
   ```powershell
   cd backend
   Copy-Item .env.example .env
   ```
3. Jalankan migrasi, seed, dan server dev:
   ```powershell
   npm install
   npm run migrate
   npm run seed
   npm run dev
   ```

### Menjalankan Pengujian Backend
```powershell
cd backend
npm run build
npm test
```
Untuk menjalankan integration test penuh terhadap PostgreSQL langsung (termasuk simulasi race condition `TC-07` double booking):
```powershell
$env:TEST_DATABASE_URL="postgresql://aurora_admin:aurora_secret_password@localhost:5433/aurora_kost"
npm test
```

---

## Cara Menjalankan & Build Aplikasi Mobile Flutter (Aurora Kost)

1. Pastikan backend berjalan di port `3000`.
2. Konfigurasi URL API di aplikasi Flutter:
   - **Android Emulator**: default otomatis ke `http://10.0.2.2:3000`
   - **Perangkat Android Fisik (Wi-Fi sama)**: buka menu **Akun** → ikon **Server (DNS)** di kanan atas → masukkan `http://<IP-LOKAL-PC>:3000`
3. Jalankan analisa & test Flutter:
   ```powershell
   cd mobile
   flutter analyze
   flutter test
   ```
4. Jalankan di emulator/device Android:
   ```powershell
   flutter run
   ```
5. Build file APK ringan siap pasang (`--split-per-abi` agar ukuran file APK kecil dan responsif):
   ```powershell
   flutter build apk --release --split-per-abi
   ```
   Hasil APK berada di `mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.

---

## Backup & Restore Data

```powershell
# Backup database + file storage
.\scripts\backup.ps1

# Restore dari backup
.\scripts\restore.ps1 -DbSqlFile .\backups\aurora_kost_db_YYYYMMDD-HHMMSS.sql -StorageZipFile .\backups\aurora_kost_storage_YYYYMMDD-HHMMSS.zip
```
