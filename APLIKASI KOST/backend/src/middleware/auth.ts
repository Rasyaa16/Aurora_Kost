import { FastifyReply, FastifyRequest } from 'fastify';
import { getPool } from '../db/pool.js';
import { verifyAccessToken } from '../utils/crypto.js';
import { AppError } from '../utils/response.js';

export interface AuthUser {
  id: number;
  name: string;
  email: string;
  phone: string | null;
  role: 'USER' | 'ADMIN';
  accountStatus: 'PENDING_VERIFICATION' | 'ACTIVE' | 'SUSPENDED' | 'INACTIVE';
  sessionId: number;
}

declare module 'fastify' {
  interface FastifyRequest {
    authUser?: AuthUser;
  }
}

export async function optionalAuth(request: FastifyRequest): Promise<void> {
  const header = request.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    return;
  }
  const token = header.slice(7).trim();
  if (!token) return;

  try {
    const payload = verifyAccessToken(token);
    const db = getPool();
    const res = await db.query<{
      id: number;
      name: string;
      email: string;
      phone: string | null;
      role: 'USER' | 'ADMIN';
      account_status: 'PENDING_VERIFICATION' | 'ACTIVE' | 'SUSPENDED' | 'INACTIVE';
      revoked_at: Date | null;
      expires_at: Date;
    }>(
      `SELECT u.id, u.name, u.email, u.phone, u.role, u.account_status,
              s.revoked_at, s.expires_at
       FROM users u
       JOIN user_sessions s ON s.user_id = u.id
       WHERE u.id = $1 AND s.id = $2`,
      [Number(payload.sub), Number(payload.sessionId)]
    );

    if (res.rows.length === 0) return;
    const row = res.rows[0];
    if (row.revoked_at !== null || new Date(row.expires_at) <= new Date()) {
      return;
    }
    request.authUser = {
      id: Number(row.id),
      name: row.name,
      email: row.email,
      phone: row.phone,
      role: row.role,
      accountStatus: row.account_status,
      sessionId: Number(payload.sessionId),
    };
  } catch {
    // ignore invalid optional token
  }
}

export async function requireAuth(request: FastifyRequest, _reply: FastifyReply): Promise<void> {
  const header = request.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    throw new AppError(401, 'UNAUTHORIZED', 'Autentikasi diperlukan. Silakan login.');
  }
  const token = header.slice(7).trim();
  let payload;
  try {
    payload = verifyAccessToken(token);
  } catch {
    throw new AppError(401, 'TOKEN_EXPIRED', 'Sesi telah berakhir atau token tidak valid.');
  }

  const db = getPool();
  const res = await db.query<{
    id: number;
    name: string;
    email: string;
    phone: string | null;
    role: 'USER' | 'ADMIN';
    account_status: 'PENDING_VERIFICATION' | 'ACTIVE' | 'SUSPENDED' | 'INACTIVE';
    revoked_at: Date | null;
    expires_at: Date;
  }>(
    `SELECT u.id, u.name, u.email, u.phone, u.role, u.account_status,
            s.revoked_at, s.expires_at
     FROM users u
     JOIN user_sessions s ON s.user_id = u.id
     WHERE u.id = $1 AND s.id = $2`,
    [Number(payload.sub), Number(payload.sessionId)]
  );

  if (res.rows.length === 0) {
    throw new AppError(401, 'SESSION_INVALID', 'Sesi tidak ditemukan. Silakan login ulang.');
  }

  const row = res.rows[0];
  if (row.revoked_at !== null || new Date(row.expires_at) <= new Date()) {
    throw new AppError(401, 'SESSION_REVOKED', 'Sesi telah dicabut atau kedaluwarsa.');
  }

  if (row.account_status === 'INACTIVE') {
    throw new AppError(403, 'ACCOUNT_INACTIVE', 'Akun Anda tidak aktif.');
  }

  request.authUser = {
    id: Number(row.id),
    name: row.name,
    email: row.email,
    phone: row.phone,
    role: row.role,
    accountStatus: row.account_status,
    sessionId: Number(payload.sessionId),
  };
}

export async function requireActiveAccount(request: FastifyRequest, reply: FastifyReply): Promise<void> {
  await requireAuth(request, reply);
  if (request.authUser?.accountStatus === 'SUSPENDED') {
    throw new AppError(403, 'ACCOUNT_SUSPENDED', 'Akun Anda sedang ditangguhkan sehingga aksi ini diblokir.');
  }
  if (request.authUser?.accountStatus !== 'ACTIVE') {
    throw new AppError(403, 'ACCOUNT_NOT_ACTIVE', 'Akun harus berstatus ACTIVE untuk melakukan aksi ini.');
  }
}

export async function requireUser(request: FastifyRequest, reply: FastifyReply): Promise<void> {
  await requireActiveAccount(request, reply);
  if (request.authUser?.role !== 'USER') {
    throw new AppError(403, 'FORBIDDEN_ROLE', 'Aksi ini hanya diperuntukkan bagi role USER.');
  }
}

export async function requireAdmin(request: FastifyRequest, reply: FastifyReply): Promise<void> {
  await requireActiveAccount(request, reply);
  if (request.authUser?.role !== 'ADMIN') {
    throw new AppError(403, 'FORBIDDEN_ADMIN', 'Akses ditolak. Memerlukan hak akses ADMIN.');
  }
}
