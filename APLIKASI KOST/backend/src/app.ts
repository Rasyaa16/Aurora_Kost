import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import cors from '@fastify/cors';
import multipart from '@fastify/multipart';
import rateLimit from '@fastify/rate-limit';
import fastifyStatic from '@fastify/static';
import Fastify, { FastifyInstance } from 'fastify';
import { ZodError } from 'zod';
import { env } from './config/env.js';
import { adminManagementRoutes } from './modules/admin/admin.management.routes.js';
import { adminOperationsRoutes } from './modules/admin/admin.operations.routes.js';
import { adminRoomsRoutes } from './modules/admin/admin.rooms.routes.js';
import { authRoutes } from './modules/auth/auth.routes.js';
import { bookingsRoutes } from './modules/bookings/bookings.routes.js';
import { invoicesRoutes } from './modules/invoices/invoices.routes.js';
import { notificationsRoutes } from './modules/notifications/notifications.routes.js';
import { paymentsRoutes } from './modules/payments/payments.routes.js';
import { publicRoutes } from './modules/public/public.routes.js';
import { refundsRoutes } from './modules/refunds/refunds.routes.js';
import { reportsRoutes } from './modules/reports/reports.routes.js';
import { usersRoutes } from './modules/users/users.routes.js';
import { MAX_IMAGE_BYTES } from './utils/fileSecurity.js';
import { AppError, sendError } from './utils/response.js';

export async function buildApp(): Promise<FastifyInstance> {
  const app = Fastify({
    logger: env.nodeEnv !== 'test',
    genReqId: () => crypto.randomUUID(),
  });

  await app.register(cors, {
    origin: env.corsOrigin === '*' ? true : env.corsOrigin.split(','),
    credentials: true,
  });

  await app.register(rateLimit, {
    global: false,
  });

  await app.register(multipart, {
    limits: {
      fileSize: MAX_IMAGE_BYTES + 1024 * 64,
      files: 5,
    },
  });

  // Public storage ONLY serves /storage/public/* — private proofs/reports/exports are NEVER exposed publicly! (SYS-006)
  const publicStorageDir = path.join(env.storageDir, 'public');
  await fs.mkdir(publicStorageDir, { recursive: true });
  await app.register(fastifyStatic, {
    root: publicStorageDir,
    prefix: '/storage/public/',
    decorateReply: false,
  });

  app.get('/health', async () => ({
    status: 'ok',
    service: 'aurora-kost-api',
    timezone: 'Asia/Jakarta',
    time: new Date().toISOString(),
  }));

  // Global error handler matching PRD Section 18.4 format
  app.setErrorHandler((err: any, request, reply) => {
    if (err instanceof AppError) {
      return sendError(reply, request, err.statusCode, err.code, err.message, err.details);
    }
    if (err instanceof ZodError) {
      return sendError(
        reply,
        request,
        422,
        'VALIDATION_ERROR',
        'Data masukan tidak valid.',
        err.errors.map((e) => ({ path: e.path.join('.'), message: e.message }))
      );
    }
    if (err?.statusCode === 429) {
      return sendError(
        reply,
        request,
        429,
        'RATE_LIMIT_EXCEEDED',
        'Terlalu banyak permintaan. Silakan coba beberapa saat lagi.'
      );
    }
    request.log.error(err);
    return sendError(
      reply,
      request,
      500,
      'INTERNAL_SERVER_ERROR',
      'Terjadi kesalahan internal pada server.'
    );
  });

  await app.register(
    async (v1) => {
      await v1.register(authRoutes);
      await v1.register(usersRoutes);
      await v1.register(publicRoutes);
      await v1.register(bookingsRoutes);
      await v1.register(paymentsRoutes);
      await v1.register(invoicesRoutes);
      await v1.register(refundsRoutes);
      await v1.register(reportsRoutes);
      await v1.register(notificationsRoutes);
      await v1.register(adminRoomsRoutes);
      await v1.register(adminOperationsRoutes);
      await v1.register(adminManagementRoutes);
    },
    { prefix: '/api/v1' }
  );

  return app;
}
