import assert from 'node:assert/strict';
import test from 'node:test';
import { computeInvoiceDerivedStatus } from '../src/modules/bookings/bookings.routes.js';
import {
  generateBusinessCode,
  generateNumericOtp,
  hashPassword,
  sha256Hex,
  signAccessToken,
  verifyAccessToken,
  verifyPassword,
} from '../src/utils/crypto.js';
import { addMonthsClamped, computeMonthlyInvoiceDates } from '../src/utils/date.js';
import { detectImageSignature, MAX_IMAGE_BYTES } from '../src/utils/fileSecurity.js';

test('TC-29: Date clamping handles month transitions and leap years (Jan 31 -> Feb 28/29)', () => {
  assert.equal(addMonthsClamped('2026-01-31', 1), '2026-02-28');
  assert.equal(addMonthsClamped('2028-01-31', 1), '2028-02-29'); // leap year
  assert.equal(addMonthsClamped('2026-03-31', 1), '2026-04-30');
});

test('TC-29 & ACC-INV-01: Monthly invoice dates clamp due_day > daysInMonth', () => {
  // Check-in 2026-01-15, month 2 (Feb 2026), due_day = 31 -> dueDate must clamp to 2026-02-28
  const febInv = computeMonthlyInvoiceDates('2026-01-15', 2, 31);
  assert.equal(febInv.periodStart, '2026-02-15');
  assert.equal(febInv.periodEnd, '2026-03-14');
  assert.equal(febInv.dueDate, '2026-02-28');

  // Month 3 (Mar 2026), due_day = 5
  const marInv = computeMonthlyInvoiceDates('2026-01-15', 3, 5);
  assert.equal(marInv.periodStart, '2026-03-15');
  assert.equal(marInv.periodEnd, '2026-04-14');
  assert.equal(marInv.dueDate, '2026-03-05');
});

test('BR-PAY-06: File security inspects magic bytes and enforces 5 MB limit', () => {
  // Valid PNG signature
  const pngBuf = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00]);
  assert.equal(detectImageSignature(pngBuf).mimeType, 'image/png');

  // Valid JPEG signature
  const jpgBuf = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00]);
  assert.equal(detectImageSignature(jpgBuf).mimeType, 'image/jpeg');

  // Valid WEBP signature
  const webpBuf = Buffer.from('RIFF\x00\x00\x00\x00WEBP', 'binary');
  assert.equal(detectImageSignature(webpBuf).mimeType, 'image/webp');

  // Spoofed executable/script disguised as image must be rejected
  const fakeBuf = Buffer.from('<script>alert(1)</script>', 'utf8');
  assert.throws(() => detectImageSignature(fakeBuf), /Format file tidak valid/);

  // Empty file rejected
  assert.throws(() => detectImageSignature(Buffer.alloc(0)), /kosong/);

  // > 5 MB rejected
  const huge = Buffer.alloc(MAX_IMAGE_BYTES + 1);
  huge[0] = 0xff;
  huge[1] = 0xd8;
  huge[2] = 0xff;
  assert.throws(() => detectImageSignature(huge), /5 MB/);
});

test('Security: Password hashing uses scrypt salt and verifies correctly', () => {
  const h1 = hashPassword('AuroraSecret123!');
  const h2 = hashPassword('AuroraSecret123!');
  assert.notEqual(h1, h2); // unique random salt per hash
  assert.equal(verifyPassword('AuroraSecret123!', h1), true);
  assert.equal(verifyPassword('WrongPassword', h1), false);
});

test('Security: Access JWT & token utilities', () => {
  const token = signAccessToken({ sub: '42', role: 'USER', sessionId: '7' });
  const decoded = verifyAccessToken(token);
  assert.equal(decoded.sub, '42');
  assert.equal(decoded.role, 'USER');
  assert.equal(decoded.sessionId, '7');

  const otp = generateNumericOtp(6);
  assert.match(otp, /^\d{6}$/);
  assert.equal(sha256Hex('abc').length, 64);
  assert.match(generateBusinessCode('AUR'), /^AUR-\d{6}-[0-9A-F]{6}$/);
});

test('Invoice derived status handles PAID, CANCELLED, PAYMENT_PENDING, OVERDUE, UNPAID', () => {
  assert.equal(computeInvoiceDerivedStatus({ status: 'PAID', due_date: '2020-01-01' }), 'PAID');
  assert.equal(computeInvoiceDerivedStatus({ status: 'CANCELLED', due_date: '2020-01-01' }), 'CANCELLED');
  assert.equal(
    computeInvoiceDerivedStatus({ status: 'UNPAID', due_date: '2020-01-01', has_pending_payment: true }),
    'PAYMENT_PENDING'
  );
  assert.equal(computeInvoiceDerivedStatus({ status: 'UNPAID', due_date: '2020-01-01' }), 'OVERDUE');
  assert.equal(computeInvoiceDerivedStatus({ status: 'UNPAID', due_date: '2099-12-31' }), 'UNPAID');
});
