import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import { env } from '../config/env.js';
import { AppError } from './response.js';

export const MAX_IMAGE_BYTES = 5 * 1024 * 1024; // 5 MB (BR-PAY-06)

export interface ValidatedImage {
  mimeType: 'image/jpeg' | 'image/png' | 'image/webp';
  ext: 'jpg' | 'png' | 'webp';
  size: number;
}

/**
 * Inspect magic bytes (file signature) instead of trusting filename or Content-Type header (BR-PAY-06).
 */
export function detectImageSignature(buf: Buffer): ValidatedImage {
  if (!buf || buf.length === 0) {
    throw new AppError(422, 'EMPTY_FILE', 'File unggahan tidak boleh kosong.');
  }
  if (buf.length > MAX_IMAGE_BYTES) {
    throw new AppError(422, 'FILE_TOO_LARGE', 'Ukuran file melebihi batas maksimal 5 MB.');
  }

  // JPEG: FF D8 FF
  if (buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) {
    return { mimeType: 'image/jpeg', ext: 'jpg', size: buf.length };
  }

  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (
    buf.length >= 8 &&
    buf[0] === 0x89 &&
    buf[1] === 0x50 &&
    buf[2] === 0x4e &&
    buf[3] === 0x47 &&
    buf[4] === 0x0d &&
    buf[5] === 0x0a &&
    buf[6] === 0x1a &&
    buf[7] === 0x0a
  ) {
    return { mimeType: 'image/png', ext: 'png', size: buf.length };
  }

  // WEBP: RIFF....WEBP
  if (
    buf.length >= 12 &&
    buf.subarray(0, 4).toString('ascii') === 'RIFF' &&
    buf.subarray(8, 12).toString('ascii') === 'WEBP'
  ) {
    return { mimeType: 'image/webp', ext: 'webp', size: buf.length };
  }

  throw new AppError(
    422,
    'INVALID_FILE_TYPE',
    'Format file tidak valid. Hanya gambar JPG, PNG, atau WEBP yang diperbolehkan.'
  );
}

export async function saveUploadedImage(
  buf: Buffer,
  visibility: 'public' | 'private',
  folder: string
): Promise<{ relativePath: string; validated: ValidatedImage }> {
  const validated = detectImageSignature(buf);
  const randomName = `${crypto.randomUUID()}.${validated.ext}`;
  const relativePath = path.posix.join(visibility, folder, randomName);
  const fullPath = path.join(env.storageDir, visibility, folder, randomName);
  await fs.mkdir(path.dirname(fullPath), { recursive: true });
  await fs.writeFile(fullPath, buf);
  return { relativePath, validated };
}

export async function deleteStoredFile(relativePath: string | null | undefined): Promise<void> {
  if (!relativePath) return;
  const safePath = path.normalize(relativePath).replace(/^(\.\.(\/|\\|$))+/, '');
  const fullPath = path.join(env.storageDir, safePath);
  if (!fullPath.startsWith(env.storageDir)) return;
  try {
    await fs.unlink(fullPath);
  } catch {
    // ignore missing file
  }
}

export function resolveStoredFilePath(relativePath: string): string {
  const safePath = path.normalize(relativePath).replace(/^(\.\.(\/|\\|$))+/, '');
  const fullPath = path.join(env.storageDir, safePath);
  if (!fullPath.startsWith(env.storageDir)) {
    throw new AppError(400, 'INVALID_PATH', 'Path file tidak valid.');
  }
  return fullPath;
}
