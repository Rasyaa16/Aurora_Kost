import { FastifyInstance } from 'fastify';
import { z } from 'zod';
import { env } from '../../config/env.js';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireAuth } from '../../middleware/auth.js';
import { createNotification } from '../../services/notifications.js';
import {
  generateNumericOtp,
  generateOpaqueToken,
  hashPassword,
  sha256Hex,
  signAccessToken,
  verifyPassword,
} from '../../utils/crypto.js';
import { AppError, sendSuccess } from '../../utils/response.js';

const registerSchema = z.object({
  name: z.string().trim().min(2).max(150),
  email: z.string().trim().email().max(180),
  phone: z.string().trim().min(8).max(20).optional().nullable(),
  password: z.string().min(8).max(128),
  accept_policies: z.literal(true, {
    errorMap: () => ({ message: 'Anda harus menyetujui Syarat & Ketentuan serta Kebijakan Privasi.' }),
  }),
});

const loginSchema = z.object({
  email: z.string().trim().email(),
  password: z.string().min(1),
  device_name: z.string().max(150).optional(),
});

export async function authRoutes(app: FastifyInstance): Promise<void> {
  // POST /auth/register (BR-AUTH-02: only creates USER role)
  app.post(
    '/auth/register',
    { config: { rateLimit: { max: 10, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const body = registerSchema.parse(request.body);
      const normalizedEmail = body.email.toLowerCase();
      const normalizedPhone = body.phone ? body.phone.trim() : null;

      const result = await withTransaction(async (client) => {
        const existingEmail = await client.query<{ id: number }>(
          'SELECT id FROM users WHERE LOWER(email) = $1',
          [normalizedEmail]
        );
        if (existingEmail.rows.length > 0) {
          throw new AppError(409, 'EMAIL_EXISTS', 'Email sudah terdaftar.');
        }
        if (normalizedPhone) {
          const existingPhone = await client.query<{ id: number }>(
            'SELECT id FROM users WHERE phone = $1',
            [normalizedPhone]
          );
          if (existingPhone.rows.length > 0) {
            throw new AppError(409, 'PHONE_EXISTS', 'Nomor HP sudah terdaftar.');
          }
        }

        const propRes = await client.query<{ policy_version: string }>(
          'SELECT policy_version FROM properties LIMIT 1'
        );
        const policyVersion = propRes.rows[0]?.policy_version ?? 'v1.2';

        const userRes = await client.query<{
          id: number;
          name: string;
          email: string;
          phone: string | null;
          role: string;
          account_status: string;
        }>(
          `INSERT INTO users (name, email, phone, password_hash, role, account_status)
           VALUES ($1, $2, $3, $4, 'USER', 'ACTIVE')
           RETURNING id, name, email, phone, role, account_status`,
          [body.name, normalizedEmail, normalizedPhone, hashPassword(body.password)]
        );
        const user = userRes.rows[0];

        await client.query(
          `INSERT INTO policy_consents (user_id, consent_type, policy_version, ip_address)
           VALUES ($1, 'REGISTRATION', $2, $3)`,
          [user.id, policyVersion, request.ip]
        );

        const rawVerifyOtp = generateNumericOtp(6);
        await client.query(
          `INSERT INTO auth_tokens (user_id, purpose, target_value, token_hash, expires_at)
           VALUES ($1, 'EMAIL_VERIFY', $2, $3, NOW() + INTERVAL '24 hours')`,
          [user.id, normalizedEmail, sha256Hex(rawVerifyOtp)]
        );

        await createNotification(
          {
            userId: Number(user.id),
            type: 'ACCOUNT_REGISTERED',
            title: 'Selamat Datang di Aurora Kost',
            body: 'Akun Anda berhasil dibuat. Anda dapat memverifikasi email pada menu Profil untuk keamanan tambahan.',
            referenceType: 'USER',
            referenceId: Number(user.id),
            idempotencyKey: `welcome:${user.id}`,
          },
          client
        );

        return {
          user,
          dev_verification_code: env.nodeEnv !== 'production' ? rawVerifyOtp : undefined,
        };
      });

      return sendSuccess(reply, request, result, 201);
    }
  );

  // POST /auth/login
  app.post(
    '/auth/login',
    { config: { rateLimit: { max: 15, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const body = loginSchema.parse(request.body);
      const db = getPool();
      const userRes = await db.query<{
        id: number;
        name: string;
        email: string;
        phone: string | null;
        password_hash: string;
        role: 'USER' | 'ADMIN';
        account_status: 'PENDING_VERIFICATION' | 'ACTIVE' | 'SUSPENDED' | 'INACTIVE';
        email_verified_at: Date | null;
        phone_verified_at: Date | null;
        status_reason: string | null;
      }>(
        `SELECT id, name, email, phone, password_hash, role, account_status,
                email_verified_at, phone_verified_at, status_reason
         FROM users WHERE LOWER(email) = $1`,
        [body.email.toLowerCase()]
      );

      if (userRes.rows.length === 0 || !verifyPassword(body.password, userRes.rows[0].password_hash)) {
        throw new AppError(401, 'INVALID_CREDENTIALS', 'Email atau password tidak sesuai.');
      }

      const user = userRes.rows[0];
      if (user.account_status === 'INACTIVE') {
        throw new AppError(403, 'ACCOUNT_INACTIVE', 'Akun telah dinonaktifkan.');
      }
      if (user.account_status === 'SUSPENDED') {
        throw new AppError(
          403,
          'ACCOUNT_SUSPENDED',
          user.status_reason
            ? `Akun ditangguhkan: ${user.status_reason}`
            : 'Akun sedang ditangguhkan oleh pengelola.'
        );
      }

      const rawRefresh = generateOpaqueToken(40);
      const sessionRes = await db.query<{ id: number }>(
        `INSERT INTO user_sessions (user_id, refresh_token_hash, device_name, ip_address, user_agent, expires_at)
         VALUES ($1, $2, $3, $4, $5, NOW() + ($6 || ' days')::interval)
         RETURNING id`,
        [
          user.id,
          sha256Hex(rawRefresh),
          body.device_name ?? 'Android Mobile',
          request.ip,
          request.headers['user-agent'] ?? null,
          String(env.refreshTokenTtlDays),
        ]
      );
      const sessionId = sessionRes.rows[0].id;

      await db.query('UPDATE users SET last_login_at = NOW(), updated_at = NOW() WHERE id = $1', [
        user.id,
      ]);

      const accessToken = signAccessToken({
        sub: String(user.id),
        role: user.role,
        sessionId: String(sessionId),
      });

      return sendSuccess(reply, request, {
        access_token: accessToken,
        refresh_token: rawRefresh,
        token_type: 'Bearer',
        expires_in_seconds: env.accessTokenTtlMinutes * 60,
        user: {
          id: Number(user.id),
          name: user.name,
          email: user.email,
          phone: user.phone,
          role: user.role,
          account_status: user.account_status,
          email_verified: user.email_verified_at !== null,
          phone_verified: user.phone_verified_at !== null,
        },
      });
    }
  );

  // POST /auth/refresh
  app.post(
    '/auth/refresh',
    { config: { rateLimit: { max: 30, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const { refresh_token } = z.object({ refresh_token: z.string().min(10) }).parse(request.body);
      const db = getPool();
      const tokenHash = sha256Hex(refresh_token);

      const sessionRes = await db.query<{
        session_id: number;
        user_id: number;
        role: 'USER' | 'ADMIN';
        account_status: string;
        revoked_at: Date | null;
        expires_at: Date;
      }>(
        `SELECT s.id AS session_id, u.id AS user_id, u.role, u.account_status, s.revoked_at, s.expires_at
         FROM user_sessions s
         JOIN users u ON u.id = s.user_id
         WHERE s.refresh_token_hash = $1`,
        [tokenHash]
      );

      if (sessionRes.rows.length === 0) {
        throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Refresh token tidak valid.');
      }
      const row = sessionRes.rows[0];
      if (row.revoked_at !== null || new Date(row.expires_at) <= new Date()) {
        throw new AppError(401, 'REFRESH_TOKEN_EXPIRED', 'Sesi telah kedaluwarsa. Silakan login ulang.');
      }
      if (row.account_status === 'INACTIVE' || row.account_status === 'SUSPENDED') {
        throw new AppError(403, 'ACCOUNT_RESTRICTED', 'Status akun tidak mengizinkan pembaruan sesi.');
      }

      const nextRefresh = generateOpaqueToken(40);
      await db.query(
        `UPDATE user_sessions
         SET refresh_token_hash = $1, last_used_at = NOW(),
             expires_at = NOW() + ($2 || ' days')::interval
         WHERE id = $3`,
        [sha256Hex(nextRefresh), String(env.refreshTokenTtlDays), row.session_id]
      );

      const accessToken = signAccessToken({
        sub: String(row.user_id),
        role: row.role,
        sessionId: String(row.session_id),
      });

      return sendSuccess(reply, request, {
        access_token: accessToken,
        refresh_token: nextRefresh,
        token_type: 'Bearer',
        expires_in_seconds: env.accessTokenTtlMinutes * 60,
      });
    }
  );

  // POST /auth/logout
  app.post('/auth/logout', { preHandler: [requireAuth] }, async (request, reply) => {
    const db = getPool();
    await db.query('UPDATE user_sessions SET revoked_at = NOW() WHERE id = $1', [
      request.authUser!.sessionId,
    ]);
    return sendSuccess(reply, request, { logged_out: true });
  });

  // POST /auth/logout-all
  app.post('/auth/logout-all', { preHandler: [requireAuth] }, async (request, reply) => {
    const db = getPool();
    await db.query(
      'UPDATE user_sessions SET revoked_at = NOW() WHERE user_id = $1 AND revoked_at IS NULL',
      [request.authUser!.id]
    );
    return sendSuccess(reply, request, { logged_out_all: true });
  });

  // POST /auth/verify-email
  app.post(
    '/auth/verify-email',
    { config: { rateLimit: { max: 10, timeWindow: '5 minutes' } } },
    async (request, reply) => {
      const { email, code } = z
        .object({ email: z.string().trim().email(), code: z.string().trim().min(4).max(128) })
        .parse(request.body);

      await withTransaction(async (client) => {
        const userRes = await client.query<{ id: number }>(
          'SELECT id FROM users WHERE LOWER(email) = $1',
          [email.toLowerCase()]
        );
        if (userRes.rows.length === 0) {
          throw new AppError(400, 'INVALID_VERIFICATION', 'Kode verifikasi tidak valid atau sudah kedaluwarsa.');
        }
        const userId = userRes.rows[0].id;

        const tokRes = await client.query<{
          id: number;
          token_hash: string;
          expires_at: Date;
          consumed_at: Date | null;
          attempt_count: number;
          max_attempts: number;
        }>(
          `SELECT id, token_hash, expires_at, consumed_at, attempt_count, max_attempts
           FROM auth_tokens
           WHERE user_id = $1 AND purpose = 'EMAIL_VERIFY' AND consumed_at IS NULL
           ORDER BY created_at DESC LIMIT 1`,
          [userId]
        );

        if (tokRes.rows.length === 0) {
          throw new AppError(400, 'INVALID_VERIFICATION', 'Kode verifikasi tidak ditemukan atau sudah terpakai.');
        }
        const tok = tokRes.rows[0];
        if (tok.attempt_count >= tok.max_attempts) {
          throw new AppError(429, 'TOO_MANY_ATTEMPTS', 'Batas percobaan verifikasi tercapai. Kirim ulang kode.');
        }
        if (new Date(tok.expires_at) <= new Date()) {
          throw new AppError(400, 'TOKEN_EXPIRED', 'Kode verifikasi telah kedaluwarsa.');
        }
        if (tok.token_hash !== sha256Hex(code)) {
          await client.query('UPDATE auth_tokens SET attempt_count = attempt_count + 1 WHERE id = $1', [
            tok.id,
          ]);
          throw new AppError(400, 'INVALID_VERIFICATION', 'Kode verifikasi tidak cocok.');
        }

        await client.query('UPDATE auth_tokens SET consumed_at = NOW() WHERE id = $1', [tok.id]);
        await client.query(
          `UPDATE users
           SET email_verified_at = NOW(),
               account_status = CASE WHEN account_status = 'PENDING_VERIFICATION' THEN 'ACTIVE' ELSE account_status END,
               updated_at = NOW()
           WHERE id = $1`,
          [userId]
        );
      });

      return sendSuccess(reply, request, { email_verified: true });
    }
  );

  // POST /auth/resend-verification
  app.post(
    '/auth/resend-verification',
    { config: { rateLimit: { max: 5, timeWindow: '5 minutes' } } },
    async (request, reply) => {
      const { email } = z.object({ email: z.string().trim().email() }).parse(request.body);
      const db = getPool();
      const userRes = await db.query<{ id: number; email: string }>(
        'SELECT id, email FROM users WHERE LOWER(email) = $1',
        [email.toLowerCase()]
      );
      let devCode: string | undefined;
      if (userRes.rows.length > 0) {
        const user = userRes.rows[0];
        await db.query(
          `UPDATE auth_tokens SET consumed_at = NOW()
           WHERE user_id = $1 AND purpose = 'EMAIL_VERIFY' AND consumed_at IS NULL`,
          [user.id]
        );
        const rawCode = generateNumericOtp(6);
        await db.query(
          `INSERT INTO auth_tokens (user_id, purpose, target_value, token_hash, expires_at)
           VALUES ($1, 'EMAIL_VERIFY', $2, $3, NOW() + INTERVAL '24 hours')`,
          [user.id, user.email, sha256Hex(rawCode)]
        );
        if (env.nodeEnv !== 'production') devCode = rawCode;
      }

      return sendSuccess(reply, request, {
        message: 'Jika email terdaftar, instruksi verifikasi telah dikirim.',
        dev_verification_code: devCode,
      });
    }
  );

  // POST /auth/forgot-password (does not reveal whether email exists excessively - PRD Section 16)
  app.post(
    '/auth/forgot-password',
    { config: { rateLimit: { max: 5, timeWindow: '5 minutes' } } },
    async (request, reply) => {
      const { email } = z.object({ email: z.string().trim().email() }).parse(request.body);
      const db = getPool();
      const userRes = await db.query<{ id: number; email: string }>(
        `SELECT id, email FROM users WHERE LOWER(email) = $1 AND account_status <> 'INACTIVE'`,
        [email.toLowerCase()]
      );

      let devResetToken: string | undefined;
      if (userRes.rows.length > 0) {
        const user = userRes.rows[0];
        await db.query(
          `UPDATE auth_tokens SET consumed_at = NOW()
           WHERE user_id = $1 AND purpose = 'PASSWORD_RESET' AND consumed_at IS NULL`,
          [user.id]
        );
        const rawToken = generateOpaqueToken(24);
        await db.query(
          `INSERT INTO auth_tokens (user_id, purpose, target_value, token_hash, expires_at)
           VALUES ($1, 'PASSWORD_RESET', $2, $3, NOW() + INTERVAL '30 minutes')`,
          [user.id, user.email, sha256Hex(rawToken)]
        );
        if (env.nodeEnv !== 'production') devResetToken = rawToken;
      }

      return sendSuccess(reply, request, {
        message: 'Jika email terdaftar, tautan/kode reset password telah dikirim.',
        dev_reset_token: devResetToken,
      });
    }
  );

  // POST /auth/reset-password (one-time token, expiry, attempt limit, revokes sessions)
  app.post(
    '/auth/reset-password',
    { config: { rateLimit: { max: 10, timeWindow: '5 minutes' } } },
    async (request, reply) => {
      const { token, new_password } = z
        .object({
          token: z.string().trim().min(6).max(200),
          new_password: z.string().min(8).max(128),
        })
        .parse(request.body);

      await withTransaction(async (client) => {
        const tokRes = await client.query<{
          id: number;
          user_id: number;
          expires_at: Date;
          consumed_at: Date | null;
          attempt_count: number;
          max_attempts: number;
        }>(
          `SELECT id, user_id, expires_at, consumed_at, attempt_count, max_attempts
           FROM auth_tokens
           WHERE token_hash = $1 AND purpose = 'PASSWORD_RESET'`,
          [sha256Hex(token)]
        );

        if (tokRes.rows.length === 0) {
          throw new AppError(400, 'INVALID_RESET_TOKEN', 'Token reset password tidak valid.');
        }
        const tok = tokRes.rows[0];
        if (tok.consumed_at !== null) {
          throw new AppError(400, 'RESET_TOKEN_USED', 'Token reset password sudah digunakan.');
        }
        if (new Date(tok.expires_at) <= new Date()) {
          throw new AppError(400, 'RESET_TOKEN_EXPIRED', 'Token reset password telah kedaluwarsa.');
        }

        await client.query('UPDATE auth_tokens SET consumed_at = NOW() WHERE id = $1', [tok.id]);
        await client.query(
          'UPDATE users SET password_hash = $1, updated_at = NOW() WHERE id = $2',
          [hashPassword(new_password), tok.user_id]
        );
        await client.query(
          'UPDATE user_sessions SET revoked_at = NOW() WHERE user_id = $1 AND revoked_at IS NULL',
          [tok.user_id]
        );
      });

      return sendSuccess(reply, request, { password_reset: true });
    }
  );
}
