-- Aurora Kost Management & Booking System (PRD v1.2)
-- Greenfield PostgreSQL Baseline Migration

CREATE TABLE IF NOT EXISTS schema_migrations (
  version VARCHAR(64) PRIMARY KEY,
  applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 1. PROPERTIES & OPERATING HOURS
CREATE TABLE IF NOT EXISTS properties (
  id BIGSERIAL PRIMARY KEY,
  name VARCHAR(150) NOT NULL,
  tagline VARCHAR(200),
  address TEXT NOT NULL,
  city VARCHAR(100) NOT NULL,
  province VARCHAR(100) NOT NULL,
  postal_code VARCHAR(20),
  latitude NUMERIC(10,7),
  longitude NUMERIC(10,7),
  location_notes TEXT,
  phone VARCHAR(30) NOT NULL,
  whatsapp VARCHAR(30) NOT NULL,
  email VARCHAR(150) NOT NULL,
  description TEXT NOT NULL,
  timezone VARCHAR(64) NOT NULL DEFAULT 'Asia/Jakarta',
  default_booking_fee NUMERIC(14,2) NOT NULL DEFAULT 150000.00 CHECK (default_booking_fee >= 0),
  booking_fee_deadline_hours INTEGER NOT NULL DEFAULT 24 CHECK (booking_fee_deadline_hours >= 1),
  first_rent_deadline_days INTEGER NOT NULL DEFAULT 3 CHECK (first_rent_deadline_days >= 1),
  rejection_grace_hours INTEGER NOT NULL DEFAULT 24 CHECK (rejection_grace_hours >= 1),
  min_duration_months INTEGER NOT NULL DEFAULT 1 CHECK (min_duration_months >= 1),
  max_duration_months INTEGER NOT NULL DEFAULT 24 CHECK (max_duration_months >= min_duration_months AND max_duration_months <= 24),
  monthly_due_day INTEGER NOT NULL DEFAULT 5 CHECK (monthly_due_day BETWEEN 1 AND 31),
  reminder_days_before INTEGER[] NOT NULL DEFAULT ARRAY[7, 1, 0],
  overdue_reminder_days INTEGER[] NOT NULL DEFAULT ARRAY[1, 3, 7],
  late_fee_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  late_fee_description TEXT,
  max_room_photos INTEGER NOT NULL DEFAULT 10 CHECK (max_room_photos BETWEEN 1 AND 30),
  allow_public_area_reports_only_residents BOOLEAN NOT NULL DEFAULT TRUE,
  checkin_time VARCHAR(10) NOT NULL DEFAULT '14:00',
  checkout_time VARCHAR(10) NOT NULL DEFAULT '12:00',
  general_rules TEXT NOT NULL DEFAULT '',
  booking_policy TEXT NOT NULL DEFAULT '',
  cancellation_policy TEXT NOT NULL DEFAULT '',
  refund_policy TEXT NOT NULL DEFAULT '',
  terms_of_service TEXT NOT NULL DEFAULT '',
  privacy_policy TEXT NOT NULL DEFAULT '',
  policy_version VARCHAR(32) NOT NULL DEFAULT 'v1.2',
  faq_items JSONB NOT NULL DEFAULT '[]'::jsonb,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS property_operating_hours (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  open_time VARCHAR(10),
  close_time VARCHAR(10),
  is_closed BOOLEAN NOT NULL DEFAULT FALSE,
  note VARCHAR(255),
  CONSTRAINT uq_property_operating_hours_weekday UNIQUE (property_id, weekday)
);

-- 2. USERS, SESSIONS, TOKENS, DEVICES, CONSENTS
CREATE TABLE IF NOT EXISTS users (
  id BIGSERIAL PRIMARY KEY,
  name VARCHAR(150) NOT NULL,
  email VARCHAR(180) NOT NULL,
  phone VARCHAR(30),
  password_hash TEXT NOT NULL,
  role VARCHAR(20) NOT NULL DEFAULT 'USER' CHECK (role IN ('USER', 'ADMIN')),
  account_status VARCHAR(30) NOT NULL DEFAULT 'ACTIVE' CHECK (account_status IN ('PENDING_VERIFICATION', 'ACTIVE', 'SUSPENDED', 'INACTIVE')),
  status_reason TEXT,
  email_verified_at TIMESTAMPTZ,
  phone_verified_at TIMESTAMPTZ,
  avatar_path TEXT,
  last_login_at TIMESTAMPTZ,
  deactivated_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_users_email_lower ON users (LOWER(email));
CREATE UNIQUE INDEX IF NOT EXISTS uq_users_phone ON users (phone) WHERE phone IS NOT NULL;

CREATE TABLE IF NOT EXISTS user_sessions (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  refresh_token_hash TEXT NOT NULL UNIQUE,
  device_name VARCHAR(150),
  ip_address VARCHAR(64),
  user_agent TEXT,
  expires_at TIMESTAMPTZ NOT NULL,
  revoked_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  last_used_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_sessions_user_id ON user_sessions (user_id);

CREATE TABLE IF NOT EXISTS auth_tokens (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose VARCHAR(30) NOT NULL CHECK (purpose IN ('EMAIL_VERIFY', 'PHONE_VERIFY', 'PASSWORD_RESET', 'ADMIN_INVITE')),
  target_value VARCHAR(180),
  token_hash TEXT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  consumed_at TIMESTAMPTZ,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  max_attempts INTEGER NOT NULL DEFAULT 5,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_auth_tokens_user_purpose ON auth_tokens (user_id, purpose);
CREATE INDEX IF NOT EXISTS idx_auth_tokens_hash ON auth_tokens (token_hash);

CREATE TABLE IF NOT EXISTS user_devices (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  platform VARCHAR(30) NOT NULL CHECK (platform IN ('ANDROID', 'IOS', 'WEB')),
  push_token TEXT NOT NULL,
  device_name VARCHAR(150),
  app_version VARCHAR(40),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_devices_active_token ON user_devices (push_token) WHERE is_active = TRUE;

CREATE TABLE IF NOT EXISTS policy_consents (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  consent_type VARCHAR(40) NOT NULL CHECK (consent_type IN ('REGISTRATION', 'BOOKING')),
  policy_version VARCHAR(32) NOT NULL,
  reference_id BIGINT,
  consented_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ip_address VARCHAR(64)
);

-- 3. ROOMS, TYPES, AMENITIES, IMAGES, PRICE HISTORY
CREATE TABLE IF NOT EXISTS room_types (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  name VARCHAR(120) NOT NULL,
  description TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_room_types_property_name ON room_types (property_id, LOWER(name));

CREATE TABLE IF NOT EXISTS rooms (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  room_type_id BIGINT NOT NULL REFERENCES room_types(id) ON DELETE RESTRICT,
  room_code VARCHAR(40) NOT NULL,
  title VARCHAR(150) NOT NULL,
  floor SMALLINT NOT NULL DEFAULT 1,
  size_m2 NUMERIC(6,2) NOT NULL DEFAULT 12.00 CHECK (size_m2 > 0),
  max_occupancy SMALLINT NOT NULL DEFAULT 1 CHECK (max_occupancy >= 1),
  monthly_price NUMERIC(14,2) NOT NULL CHECK (monthly_price > 0),
  booking_fee NUMERIC(14,2) NOT NULL DEFAULT 150000.00 CHECK (booking_fee >= 0),
  booking_fee_deadline_hours_override INTEGER CHECK (booking_fee_deadline_hours_override IS NULL OR booking_fee_deadline_hours_override >= 1),
  first_rent_deadline_days_override INTEGER CHECK (first_rent_deadline_days_override IS NULL OR first_rent_deadline_days_override >= 1),
  payment_due_day_override INTEGER CHECK (payment_due_day_override IS NULL OR payment_due_day_override BETWEEN 1 AND 31),
  description TEXT NOT NULL DEFAULT '',
  house_rules TEXT NOT NULL DEFAULT '',
  status VARCHAR(20) NOT NULL DEFAULT 'AVAILABLE' CHECK (status IN ('AVAILABLE', 'RESERVED', 'OCCUPIED', 'MAINTENANCE')),
  is_featured BOOLEAN NOT NULL DEFAULT FALSE,
  featured_order INTEGER NOT NULL DEFAULT 0,
  is_published BOOLEAN NOT NULL DEFAULT TRUE,
  available_since TIMESTAMPTZ DEFAULT NOW(),
  archived_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_rooms_property_code UNIQUE (property_id, room_code)
);

CREATE INDEX IF NOT EXISTS idx_rooms_status_published ON rooms (status, is_published) WHERE archived_at IS NULL;

CREATE TABLE IF NOT EXISTS amenities (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT REFERENCES properties(id) ON DELETE CASCADE,
  name VARCHAR(100) NOT NULL,
  category VARCHAR(60) NOT NULL DEFAULT 'UMUM',
  icon_key VARCHAR(60) NOT NULL DEFAULT 'check_circle',
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS room_amenities (
  room_id BIGINT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
  amenity_id BIGINT NOT NULL REFERENCES amenities(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (room_id, amenity_id)
);

CREATE TABLE IF NOT EXISTS room_images (
  id BIGSERIAL PRIMARY KEY,
  room_id BIGINT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  mime_type VARCHAR(80) NOT NULL,
  file_size BIGINT NOT NULL CHECK (file_size > 0),
  alt_text VARCHAR(200),
  is_cover BOOLEAN NOT NULL DEFAULT FALSE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_room_images_cover ON room_images (room_id) WHERE is_cover = TRUE;

CREATE TABLE IF NOT EXISTS room_price_histories (
  id BIGSERIAL PRIMARY KEY,
  room_id BIGINT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
  old_monthly_price NUMERIC(14,2) NOT NULL,
  new_monthly_price NUMERIC(14,2) NOT NULL,
  old_booking_fee NUMERIC(14,2) NOT NULL,
  new_booking_fee NUMERIC(14,2) NOT NULL,
  effective_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  changed_by BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. BOOKINGS & STATUS HISTORIES
CREATE TABLE IF NOT EXISTS bookings (
  id BIGSERIAL PRIMARY KEY,
  booking_code VARCHAR(40) NOT NULL UNIQUE,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE RESTRICT,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  room_id BIGINT NOT NULL REFERENCES rooms(id) ON DELETE RESTRICT,
  room_code_snapshot VARCHAR(40) NOT NULL,
  room_title_snapshot VARCHAR(150) NOT NULL,
  room_type_snapshot VARCHAR(120) NOT NULL,
  checkin_date DATE NOT NULL,
  duration_months SMALLINT NOT NULL CHECK (duration_months BETWEEN 1 AND 24),
  planned_end_date DATE NOT NULL,
  actual_checkin_at TIMESTAMPTZ,
  actual_checkout_at TIMESTAMPTZ,
  monthly_price_snapshot NUMERIC(14,2) NOT NULL CHECK (monthly_price_snapshot > 0),
  booking_fee_snapshot NUMERIC(14,2) NOT NULL CHECK (booking_fee_snapshot >= 0),
  total_first_month_due_snapshot NUMERIC(14,2) NOT NULL CHECK (total_first_month_due_snapshot > 0),
  house_rules_snapshot TEXT NOT NULL DEFAULT '',
  policy_version_snapshot VARCHAR(32) NOT NULL DEFAULT 'v1.2',
  payment_due_day_snapshot INTEGER NOT NULL DEFAULT 5 CHECK (payment_due_day_snapshot BETWEEN 1 AND 31),
  first_rent_deadline_days_snapshot INTEGER NOT NULL DEFAULT 3,
  rejection_grace_hours_snapshot INTEGER NOT NULL DEFAULT 24,
  status VARCHAR(35) NOT NULL CHECK (status IN (
    'WAITING_BOOKING_FEE',
    'WAITING_FIRST_MONTH_RENT',
    'READY_TO_CHECK_IN',
    'OCCUPIED',
    'COMPLETED',
    'EXPIRED',
    'CANCELLED'
  )),
  reserved_until TIMESTAMPTZ,
  has_pending_payment BOOLEAN NOT NULL DEFAULT FALSE,
  idempotency_key VARCHAR(120),
  cancellation_reason TEXT,
  cancelled_by BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Enforce ASM-03 & ASM-04 at DB level
CREATE UNIQUE INDEX IF NOT EXISTS uq_bookings_active_room
  ON bookings (room_id)
  WHERE status IN ('WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT', 'READY_TO_CHECK_IN', 'OCCUPIED');

CREATE UNIQUE INDEX IF NOT EXISTS uq_bookings_active_user
  ON bookings (user_id)
  WHERE status IN ('WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT', 'READY_TO_CHECK_IN', 'OCCUPIED');

CREATE UNIQUE INDEX IF NOT EXISTS uq_bookings_user_idempotency
  ON bookings (user_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_bookings_status_reserved ON bookings (status, reserved_until);

CREATE TABLE IF NOT EXISTS booking_status_histories (
  id BIGSERIAL PRIMARY KEY,
  booking_id BIGINT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  from_status VARCHAR(35),
  to_status VARCHAR(35) NOT NULL,
  changed_by BIGINT REFERENCES users(id) ON DELETE SET NULL,
  reason TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. FINANCIAL: PAYMENT ACCOUNTS, RENT INVOICES, PAYMENTS, REFUNDS
CREATE TABLE IF NOT EXISTS payment_accounts (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  bank_name VARCHAR(100) NOT NULL,
  account_number VARCHAR(60) NOT NULL,
  account_holder VARCHAR(150) NOT NULL,
  branch VARCHAR(120),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  display_order INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS rent_invoices (
  id BIGSERIAL PRIMARY KEY,
  booking_id BIGINT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  invoice_number VARCHAR(50) NOT NULL UNIQUE,
  billing_period_start DATE NOT NULL,
  billing_period_end DATE NOT NULL,
  billing_month SMALLINT NOT NULL CHECK (billing_month >= 2),
  due_date DATE NOT NULL,
  amount NUMERIC(14,2) NOT NULL CHECK (amount > 0),
  status VARCHAR(25) NOT NULL DEFAULT 'UNPAID' CHECK (status IN ('UNPAID', 'PAID', 'CANCELLED')),
  paid_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_rent_invoices_booking_month UNIQUE (booking_id, billing_month)
);

CREATE INDEX IF NOT EXISTS idx_rent_invoices_due_status ON rent_invoices (status, due_date);

CREATE TABLE IF NOT EXISTS payments (
  id BIGSERIAL PRIMARY KEY,
  booking_id BIGINT NOT NULL REFERENCES bookings(id) ON DELETE RESTRICT,
  invoice_id BIGINT REFERENCES rent_invoices(id) ON DELETE RESTRICT,
  payment_account_id BIGINT NOT NULL REFERENCES payment_accounts(id) ON DELETE RESTRICT,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  payment_type VARCHAR(30) NOT NULL CHECK (payment_type IN ('BOOKING_FEE', 'FIRST_MONTH_RENT', 'MONTHLY_RENT')),
  amount NUMERIC(14,2) NOT NULL CHECK (amount > 0),
  payment_method VARCHAR(40) NOT NULL DEFAULT 'BANK_TRANSFER',
  sender_name VARCHAR(150) NOT NULL,
  external_reference VARCHAR(120),
  proof_file_path TEXT NOT NULL,
  proof_mime_type VARCHAR(80) NOT NULL,
  proof_file_size BIGINT NOT NULL CHECK (proof_file_size > 0),
  status VARCHAR(20) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'VERIFIED', 'REJECTED')),
  submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  verified_at TIMESTAMPTZ,
  verified_by BIGINT REFERENCES users(id) ON DELETE SET NULL,
  rejected_at TIMESTAMPTZ,
  rejection_reason TEXT,
  idempotency_key VARCHAR(120),
  payment_account_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_verified_invoice
  ON payments (invoice_id)
  WHERE invoice_id IS NOT NULL AND status = 'VERIFIED';

CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_user_idempotency
  ON payments (user_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_payments_status ON payments (status, submitted_at);

CREATE TABLE IF NOT EXISTS refunds (
  id BIGSERIAL PRIMARY KEY,
  payment_id BIGINT NOT NULL REFERENCES payments(id) ON DELETE RESTRICT,
  booking_id BIGINT NOT NULL REFERENCES bookings(id) ON DELETE RESTRICT,
  requested_by BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  amount NUMERIC(14,2) NOT NULL CHECK (amount > 0),
  reason TEXT NOT NULL,
  recipient_bank VARCHAR(100) NOT NULL,
  recipient_account_number VARCHAR(60) NOT NULL,
  recipient_account_holder VARCHAR(150) NOT NULL,
  status VARCHAR(25) NOT NULL DEFAULT 'REQUESTED' CHECK (status IN ('REQUESTED', 'APPROVED', 'PROCESSING', 'REFUNDED', 'REJECTED', 'FAILED')),
  approved_by BIGINT REFERENCES users(id) ON DELETE SET NULL,
  approved_at TIMESTAMPTZ,
  processed_by BIGINT REFERENCES users(id) ON DELETE SET NULL,
  transfer_reference VARCHAR(120),
  proof_file_path TEXT,
  processed_at TIMESTAMPTZ,
  failure_reason TEXT,
  rejection_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 6. FACILITY REPORTS & HISTORIES
CREATE TABLE IF NOT EXISTS reports (
  id BIGSERIAL PRIMARY KEY,
  report_code VARCHAR(40) NOT NULL UNIQUE,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE RESTRICT,
  room_id BIGINT REFERENCES rooms(id) ON DELETE SET NULL,
  booking_id BIGINT REFERENCES bookings(id) ON DELETE SET NULL,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  category VARCHAR(60) NOT NULL CHECK (category IN ('LISTRIK', 'AIR_PLUMBING', 'AC', 'FURNITUR', 'KEBERSIHAN', 'INTERNET', 'KEAMANAN', 'AREA_UMUM', 'LAINNYA')),
  title VARCHAR(180) NOT NULL,
  description TEXT NOT NULL,
  priority VARCHAR(20) NOT NULL DEFAULT 'MEDIUM' CHECK (priority IN ('LOW', 'MEDIUM', 'HIGH', 'URGENT')),
  status VARCHAR(25) NOT NULL DEFAULT 'REPORTED' CHECK (status IN ('REPORTED', 'REVIEWED', 'PROCESSING', 'RESOLVED', 'REJECTED_CLOSED')),
  assigned_to VARCHAR(150),
  assigned_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
  resolution_note TEXT,
  resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS report_attachments (
  id BIGSERIAL PRIMARY KEY,
  report_id BIGINT NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  mime_type VARCHAR(80) NOT NULL,
  file_size BIGINT NOT NULL CHECK (file_size > 0),
  is_private BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS report_status_histories (
  id BIGSERIAL PRIMARY KEY,
  report_id BIGINT NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
  from_status VARCHAR(25),
  to_status VARCHAR(25) NOT NULL,
  response TEXT,
  assigned_to VARCHAR(150),
  changed_by BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 7. CONTENT: BANNERS, NEWS, ANNOUNCEMENTS
CREATE TABLE IF NOT EXISTS banners (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  title VARCHAR(160) NOT NULL,
  description TEXT,
  image_path TEXT NOT NULL,
  button_label VARCHAR(60),
  target_type VARCHAR(30) NOT NULL DEFAULT 'INTERNAL' CHECK (target_type IN ('INTERNAL', 'ROOM', 'EXTERNAL_URL', 'NONE')),
  target_value TEXT,
  audience VARCHAR(20) NOT NULL DEFAULT 'ALL' CHECK (audience IN ('PUBLIC', 'RESIDENTS', 'ALL')),
  status VARCHAR(20) NOT NULL DEFAULT 'PUBLISHED' CHECK (status IN ('DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED')),
  start_at TIMESTAMPTZ,
  end_at TIMESTAMPTZ,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_by BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS news_posts (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  title VARCHAR(200) NOT NULL,
  slug VARCHAR(220) NOT NULL,
  summary TEXT NOT NULL,
  content TEXT NOT NULL,
  thumbnail_path TEXT,
  author_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  status VARCHAR(20) NOT NULL DEFAULT 'PUBLISHED' CHECK (status IN ('DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED')),
  published_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_news_posts_property_slug UNIQUE (property_id, slug)
);

CREATE TABLE IF NOT EXISTS announcements (
  id BIGSERIAL PRIMARY KEY,
  property_id BIGINT NOT NULL REFERENCES properties(id) ON DELETE CASCADE,
  title VARCHAR(200) NOT NULL,
  content TEXT NOT NULL,
  audience VARCHAR(20) NOT NULL DEFAULT 'ALL' CHECK (audience IN ('PUBLIC', 'RESIDENTS', 'ALL')),
  priority VARCHAR(20) NOT NULL DEFAULT 'NORMAL' CHECK (priority IN ('LOW', 'NORMAL', 'HIGH', 'URGENT')),
  status VARCHAR(20) NOT NULL DEFAULT 'PUBLISHED' CHECK (status IN ('DRAFT', 'SCHEDULED', 'PUBLISHED', 'ARCHIVED')),
  start_at TIMESTAMPTZ,
  end_at TIMESTAMPTZ,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_by BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 8. NOTIFICATIONS, AUDIT LOGS, EXPORTS, SCHEDULER RUNS
CREATE TABLE IF NOT EXISTS notifications (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type VARCHAR(60) NOT NULL,
  channel VARCHAR(20) NOT NULL DEFAULT 'IN_APP' CHECK (channel IN ('IN_APP', 'EMAIL', 'PUSH')),
  title VARCHAR(200) NOT NULL,
  body TEXT NOT NULL,
  reference_type VARCHAR(50),
  reference_id BIGINT,
  idempotency_key VARCHAR(150),
  read_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_notifications_idempotency
  ON notifications (user_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_notifications_user_unread ON notifications (user_id, read_at);

CREATE TABLE IF NOT EXISTS admin_audit_logs (
  id BIGSERIAL PRIMARY KEY,
  actor_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  action VARCHAR(80) NOT NULL,
  resource_type VARCHAR(60) NOT NULL,
  resource_id BIGINT,
  old_value JSONB,
  new_value JSONB,
  reason TEXT,
  request_id VARCHAR(80),
  ip_address VARCHAR(64),
  user_agent TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_created ON admin_audit_logs (created_at DESC);

CREATE TABLE IF NOT EXISTS export_jobs (
  id BIGSERIAL PRIMARY KEY,
  requested_by BIGINT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  report_type VARCHAR(50) NOT NULL,
  format VARCHAR(10) NOT NULL CHECK (format IN ('CSV', 'XLSX', 'PDF')),
  filters JSONB NOT NULL DEFAULT '{}'::jsonb,
  file_path TEXT NOT NULL,
  mime_type VARCHAR(100) NOT NULL,
  file_size BIGINT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS scheduler_runs (
  id BIGSERIAL PRIMARY KEY,
  job_name VARCHAR(60) NOT NULL,
  status VARCHAR(20) NOT NULL CHECK (status IN ('SUCCESS', 'FAILED')),
  records_processed INTEGER NOT NULL DEFAULT 0,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  error_message TEXT,
  started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  finished_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
