import fs from 'node:fs/promises';
import { FastifyInstance } from 'fastify';
import { getPool, withTransaction } from '../../db/pool.js';
import { requireActiveAccount, requireAuth, requireUser } from '../../middleware/auth.js';
import { createNotification, notifyAllAdmins } from '../../services/notifications.js';
import { resolveStoredFilePath, saveUploadedImage } from '../../utils/fileSecurity.js';
import { AppError, sendSuccess } from '../../utils/response.js';

interface ParsedMultipartUpload {
  fields: Record<string, string>;
  fileBuffer: Buffer | null;
}

async function parseMultipartWithProof(request: any): Promise<ParsedMultipartUpload> {
  const parts = request.parts();
  const fields: Record<string, string> = {};
  let fileBuffer: Buffer | null = null;

  for await (const part of parts) {
    if (part.type === 'file') {
      if (part.fieldname === 'proof' || !fileBuffer) {
        fileBuffer = await part.toBuffer();
      } else {
        await part.toBuffer();
      }
    } else {
      fields[part.fieldname] = String(part.value ?? '');
    }
  }
  return { fields, fileBuffer };
}

export async function paymentsRoutes(app: FastifyInstance): Promise<void> {
  // GET /payment-accounts (active bank accounts for manual transfer)
  app.get('/payment-accounts', async (request, reply) => {
    const db = getPool();
    const res = await db.query(
      `SELECT id, bank_name, account_number, account_holder, branch, display_order
       FROM payment_accounts
       WHERE is_active = TRUE
       ORDER BY display_order ASC, id ASC`
    );
    return sendSuccess(
      reply,
      request,
      res.rows.map((r) => ({ ...r, id: Number(r.id) }))
    );
  });

  // GET /payments (User's own payment history)
  app.get('/payments', { preHandler: [requireActiveAccount] }, async (request, reply) => {
    const db = getPool();
    const isAdmin = request.authUser!.role === 'ADMIN';
    const q = request.query as { status?: string; payment_type?: string };

    const conditions: string[] = [];
    const params: any[] = [];
    let idx = 1;

    if (!isAdmin) {
      conditions.push(`p.user_id = $${idx}`);
      params.push(request.authUser!.id);
      idx++;
    }
    if (q.status) {
      conditions.push(`p.status = $${idx}`);
      params.push(q.status);
      idx++;
    }
    if (q.payment_type) {
      conditions.push(`p.payment_type = $${idx}`);
      params.push(q.payment_type);
      idx++;
    }

    const whereSql = conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';
    const res = await db.query(
      `SELECT p.*, b.booking_code, b.room_code_snapshot, ri.invoice_number
       FROM payments p
       JOIN bookings b ON b.id = p.booking_id
       LEFT JOIN rent_invoices ri ON ri.id = p.invoice_id
       ${whereSql}
       ORDER BY p.submitted_at DESC`,
      params
    );

    return sendSuccess(
      reply,
      request,
      res.rows.map((p) => ({
        id: Number(p.id),
        booking_id: Number(p.booking_id),
        booking_code: p.booking_code,
        room_code: p.room_code_snapshot,
        invoice_id: p.invoice_id ? Number(p.invoice_id) : null,
        invoice_number: p.invoice_number,
        payment_account_id: Number(p.payment_account_id),
        payment_account_snapshot: p.payment_account_snapshot,
        payment_type: p.payment_type,
        amount: Number(p.amount),
        payment_method: p.payment_method,
        sender_name: p.sender_name,
        external_reference: p.external_reference,
        status: p.status,
        submitted_at: p.submitted_at,
        verified_at: p.verified_at,
        rejected_at: p.rejected_at,
        rejection_reason: p.rejection_reason,
        proof_endpoint: `/api/v1/payments/${p.id}/proof`,
      }))
    );
  });

  // POST /bookings/:id/payments (Upload booking fee or first month rent proof)
  app.post(
    '/bookings/:id/payments',
    {
      preHandler: [requireUser],
      config: { rateLimit: { max: 20, timeWindow: '5 minutes' } },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const bookingId = Number(id);
      const userId = request.authUser!.id;
      const { fields, fileBuffer } = await parseMultipartWithProof(request);

      if (!fileBuffer) {
        throw new AppError(422, 'PROOF_REQUIRED', 'Bukti transfer wajib diunggah.');
      }
      const paymentAccountId = Number(fields.payment_account_id);
      const senderName = (fields.sender_name ?? '').trim();
      const externalReference = (fields.external_reference ?? '').trim() || null;
      const idempotencyKey =
        (request.headers['idempotency-key'] as string | undefined) ??
        (fields.idempotency_key?.trim() || null);

      if (!Number.isInteger(paymentAccountId) || paymentAccountId <= 0) {
        throw new AppError(422, 'INVALID_PAYMENT_ACCOUNT', 'Rekening tujuan wajib dipilih.');
      }
      if (senderName.length < 2) {
        throw new AppError(422, 'INVALID_SENDER_NAME', 'Nama pengirim transfer wajib diisi.');
      }

      // Validate file magic bytes & save privately BEFORE or inside txn (clean up on failure)
      const saved = await saveUploadedImage(fileBuffer, 'private', 'proofs');

      try {
        const payment = await withTransaction(async (client) => {
          if (idempotencyKey) {
            const existing = await client.query(
              'SELECT * FROM payments WHERE user_id = $1 AND idempotency_key = $2',
              [userId, idempotencyKey]
            );
            if (existing.rows.length > 0) {
              return existing.rows[0];
            }
          }

          const bRes = await client.query('SELECT * FROM bookings WHERE id = $1 FOR UPDATE', [
            bookingId,
          ]);
          if (bRes.rows.length === 0) {
            throw new AppError(404, 'BOOKING_NOT_FOUND', 'Booking tidak ditemukan.');
          }
          const b = bRes.rows[0];
          if (Number(b.user_id) !== userId) {
            throw new AppError(403, 'FORBIDDEN', 'Anda tidak berhak membayar booking ini.');
          }

          let expectedType: 'BOOKING_FEE' | 'FIRST_MONTH_RENT';
          let expectedAmount: number;
          if (b.status === 'WAITING_BOOKING_FEE') {
            expectedType = 'BOOKING_FEE';
            expectedAmount = Number(b.booking_fee_snapshot);
          } else if (b.status === 'WAITING_FIRST_MONTH_RENT') {
            expectedType = 'FIRST_MONTH_RENT';
            expectedAmount = Number(b.total_first_month_due_snapshot);
          } else {
            throw new AppError(
              409,
              'BOOKING_NOT_ACCEPTING_PAYMENT',
              `Booking berstatus ${b.status} tidak menerima pembayaran tahap awal.`
            );
          }

          if (fields.payment_type && fields.payment_type !== expectedType) {
            throw new AppError(
              422,
              'PAYMENT_TYPE_MISMATCH',
              `Tahap saat ini memerlukan pembayaran ${expectedType}.`
            );
          }

          const pendingCheck = await client.query(
            `SELECT id FROM payments
             WHERE booking_id = $1 AND payment_type = $2 AND status IN ('PENDING', 'VERIFIED')`,
            [bookingId, expectedType]
          );
          if (pendingCheck.rows.length > 0) {
            throw new AppError(
              409,
              'PAYMENT_ALREADY_SUBMITTED',
              'Pembayaran untuk tahap ini sudah dikirim dan sedang diproses/terverifikasi.'
            );
          }

          const accRes = await client.query(
            'SELECT * FROM payment_accounts WHERE id = $1 AND is_active = TRUE',
            [paymentAccountId]
          );
          if (accRes.rows.length === 0) {
            throw new AppError(422, 'INACTIVE_PAYMENT_ACCOUNT', 'Rekening tujuan tidak ditemukan atau tidak aktif.');
          }
          const acc = accRes.rows[0];

          const payRes = await client.query(
            `INSERT INTO payments (
              booking_id, invoice_id, payment_account_id, user_id, payment_type,
              amount, payment_method, sender_name, external_reference,
              proof_file_path, proof_mime_type, proof_file_size,
              status, idempotency_key, payment_account_snapshot
            ) VALUES (
              $1, NULL, $2, $3, $4,
              $5, 'BANK_TRANSFER', $6, $7,
              $8, $9, $10,
              'PENDING', $11, $12::jsonb
            ) RETURNING *`,
            [
              bookingId,
              paymentAccountId,
              userId,
              expectedType,
              expectedAmount,
              senderName,
              externalReference,
              saved.relativePath,
              saved.validated.mimeType,
              saved.validated.size,
              idempotencyKey,
              JSON.stringify({
                bank_name: acc.bank_name,
                account_number: acc.account_number,
                account_holder: acc.account_holder,
                branch: acc.branch,
              }),
            ]
          );

          // Hold booking deadline while payment is PENDING (ACC-PAY-03 / TC-10)
          await client.query(
            'UPDATE bookings SET has_pending_payment = TRUE, updated_at = NOW() WHERE id = $1',
            [bookingId]
          );

          await notifyAllAdmins(
            {
              type: 'ADMIN_PAYMENT_PENDING',
              title: `Verifikasi Pembayaran ${expectedType}`,
              body: `${request.authUser!.name} mengunggah bukti pembayaran Rp${expectedAmount.toLocaleString('id-ID')} untuk booking ${b.booking_code}.`,
              referenceType: 'PAYMENT',
              referenceId: Number(payRes.rows[0].id),
              idempotencyKey: `admin-pay-pending:${payRes.rows[0].id}`,
            },
            client
          );

          return payRes.rows[0];
        });

        return sendSuccess(
          reply,
          request,
          {
            id: Number(payment.id),
            booking_id: Number(payment.booking_id),
            payment_type: payment.payment_type,
            amount: Number(payment.amount),
            status: payment.status,
            submitted_at: payment.submitted_at,
            proof_endpoint: `/api/v1/payments/${payment.id}/proof`,
          },
          201
        );
      } catch (err) {
        // Clean up uploaded proof file if DB transaction failed
        await fs.unlink(resolveStoredFilePath(saved.relativePath)).catch(() => {});
        throw err;
      }
    }
  );

  // POST /invoices/:id/payments (Pay monthly rent invoice — MUST pay oldest unpaid invoice first! ACC-INV-02)
  app.post(
    '/invoices/:id/payments',
    {
      preHandler: [requireUser],
      config: { rateLimit: { max: 20, timeWindow: '5 minutes' } },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const invoiceId = Number(id);
      const userId = request.authUser!.id;
      const { fields, fileBuffer } = await parseMultipartWithProof(request);

      if (!fileBuffer) {
        throw new AppError(422, 'PROOF_REQUIRED', 'Bukti transfer wajib diunggah.');
      }
      const paymentAccountId = Number(fields.payment_account_id);
      const senderName = (fields.sender_name ?? '').trim();
      const externalReference = (fields.external_reference ?? '').trim() || null;

      if (!Number.isInteger(paymentAccountId) || paymentAccountId <= 0) {
        throw new AppError(422, 'INVALID_PAYMENT_ACCOUNT', 'Rekening tujuan wajib dipilih.');
      }
      if (senderName.length < 2) {
        throw new AppError(422, 'INVALID_SENDER_NAME', 'Nama pengirim transfer wajib diisi.');
      }

      const saved = await saveUploadedImage(fileBuffer, 'private', 'proofs');

      try {
        const payment = await withTransaction(async (client) => {
          const invRes = await client.query(
            `SELECT ri.*, b.user_id, b.booking_code
             FROM rent_invoices ri
             JOIN bookings b ON b.id = ri.booking_id
             WHERE ri.id = $1 FOR UPDATE OF ri`,
            [invoiceId]
          );
          if (invRes.rows.length === 0) {
            throw new AppError(404, 'INVOICE_NOT_FOUND', 'Tagihan bulanan tidak ditemukan.');
          }
          const inv = invRes.rows[0];
          if (Number(inv.user_id) !== userId) {
            throw new AppError(403, 'FORBIDDEN', 'Anda tidak berhak membayar tagihan ini.');
          }
          if (inv.status !== 'UNPAID') {
            throw new AppError(
              409,
              'INVOICE_NOT_PAYABLE',
              `Tagihan berstatus ${inv.status} tidak dapat dibayar.`
            );
          }

          // Enforce oldest unpaid invoice first (ACC-INV-02 / TC-15)
          const olderUnpaid = await client.query<{ id: number; invoice_number: string }>(
            `SELECT id, invoice_number FROM rent_invoices
             WHERE booking_id = $1 AND status = 'UNPAID' AND billing_month < $2
             ORDER BY billing_month ASC LIMIT 1`,
            [inv.booking_id, inv.billing_month]
          );
          if (olderUnpaid.rows.length > 0) {
            throw new AppError(
              409,
              'OLDER_UNPAID_INVOICE_EXISTS',
              `Harap lunasi tagihan lebih lama terlebih dahulu (${olderUnpaid.rows[0].invoice_number}).`
            );
          }

          const existingPay = await client.query(
            `SELECT id FROM payments WHERE invoice_id = $1 AND status IN ('PENDING', 'VERIFIED')`,
            [invoiceId]
          );
          if (existingPay.rows.length > 0) {
            throw new AppError(
              409,
              'PAYMENT_ALREADY_SUBMITTED',
              'Pembayaran untuk tagihan ini sudah dikirim dan menunggu verifikasi atau sudah lunas.'
            );
          }

          const accRes = await client.query(
            'SELECT * FROM payment_accounts WHERE id = $1 AND is_active = TRUE',
            [paymentAccountId]
          );
          if (accRes.rows.length === 0) {
            throw new AppError(422, 'INACTIVE_PAYMENT_ACCOUNT', 'Rekening tujuan tidak valid.');
          }
          const acc = accRes.rows[0];

          const payRes = await client.query(
            `INSERT INTO payments (
              booking_id, invoice_id, payment_account_id, user_id, payment_type,
              amount, payment_method, sender_name, external_reference,
              proof_file_path, proof_mime_type, proof_file_size,
              status, payment_account_snapshot
            ) VALUES (
              $1, $2, $3, $4, 'MONTHLY_RENT',
              $5, 'BANK_TRANSFER', $6, $7,
              $8, $9, $10,
              'PENDING', $11::jsonb
            ) RETURNING *`,
            [
              inv.booking_id,
              invoiceId,
              paymentAccountId,
              userId,
              inv.amount,
              senderName,
              externalReference,
              saved.relativePath,
              saved.validated.mimeType,
              saved.validated.size,
              JSON.stringify({
                bank_name: acc.bank_name,
                account_number: acc.account_number,
                account_holder: acc.account_holder,
                branch: acc.branch,
              }),
            ]
          );

          await notifyAllAdmins(
            {
              type: 'ADMIN_PAYMENT_PENDING',
              title: `Pembayaran Tagihan ${inv.invoice_number}`,
              body: `${request.authUser!.name} mengunggah bukti pembayaran tagihan bulan ke-${inv.billing_month} sebesar Rp${Number(inv.amount).toLocaleString('id-ID')}.`,
              referenceType: 'PAYMENT',
              referenceId: Number(payRes.rows[0].id),
              idempotencyKey: `admin-inv-pay:${payRes.rows[0].id}`,
            },
            client
          );

          return payRes.rows[0];
        });

        return sendSuccess(
          reply,
          request,
          {
            id: Number(payment.id),
            booking_id: Number(payment.booking_id),
            invoice_id: Number(payment.invoice_id),
            payment_type: payment.payment_type,
            amount: Number(payment.amount),
            status: payment.status,
            submitted_at: payment.submitted_at,
            proof_endpoint: `/api/v1/payments/${payment.id}/proof`,
          },
          201
        );
      } catch (err) {
        await fs.unlink(resolveStoredFilePath(saved.relativePath)).catch(() => {});
        throw err;
      }
    }
  );

  // GET /payments/:id/proof (BR-PAY-10 / ACC-SEC-01 / TC-25: Authorized owner or Admin only!)
  app.get('/payments/:id/proof', { preHandler: [requireAuth] }, async (request, reply) => {
    const { id } = request.params as { id: string };
    const db = getPool();
    const res = await db.query<{
      user_id: number;
      proof_file_path: string;
      proof_mime_type: string;
    }>('SELECT user_id, proof_file_path, proof_mime_type FROM payments WHERE id = $1', [
      Number(id),
    ]);

    if (res.rows.length === 0) {
      throw new AppError(404, 'PAYMENT_NOT_FOUND', 'Pembayaran tidak ditemukan.');
    }
    const row = res.rows[0];
    if (request.authUser!.role !== 'ADMIN' && Number(row.user_id) !== request.authUser!.id) {
      throw new AppError(403, 'FORBIDDEN', 'Anda tidak memiliki otorisasi untuk melihat bukti pembayaran ini.');
    }

    const fullPath = resolveStoredFilePath(row.proof_file_path);
    const data = await fs.readFile(fullPath).catch(() => null);
    if (!data) {
      throw new AppError(404, 'FILE_NOT_FOUND', 'File bukti pembayaran tidak ditemukan.');
    }

    reply.header('Content-Type', row.proof_mime_type);
    reply.header('Cache-Control', 'private, no-store');
    return reply.send(data);
  });
}
