import crypto from 'node:crypto';
import jwt from 'jsonwebtoken';
import { env } from '../config/env.js';
const SCRYPT_KEYLEN = 64;
export function hashPassword(password) {
    const salt = crypto.randomBytes(16).toString('hex');
    const derived = crypto.scryptSync(password, salt, SCRYPT_KEYLEN, {
        N: 16384,
        r: 8,
        p: 1,
    });
    return `scrypt$${salt}$${derived.toString('hex')}`;
}
export function verifyPassword(password, storedHash) {
    const parts = storedHash.split('$');
    if (parts.length !== 3 || parts[0] !== 'scrypt') {
        return false;
    }
    const [, salt, hashHex] = parts;
    const expected = Buffer.from(hashHex, 'hex');
    const actual = crypto.scryptSync(password, salt, SCRYPT_KEYLEN, {
        N: 16384,
        r: 8,
        p: 1,
    });
    if (expected.length !== actual.length)
        return false;
    return crypto.timingSafeEqual(expected, actual);
}
export function sha256Hex(value) {
    return crypto.createHash('sha256').update(value).digest('hex');
}
export function generateOpaqueToken(bytes = 32) {
    return crypto.randomBytes(bytes).toString('base64url');
}
export function generateNumericOtp(digits = 6) {
    const max = 10 ** digits;
    const num = crypto.randomInt(0, max);
    return String(num).padStart(digits, '0');
}
export function generateBusinessCode(prefix) {
    const now = new Date();
    const y = now.getUTCFullYear().toString().slice(-2);
    const m = String(now.getUTCMonth() + 1).padStart(2, '0');
    const d = String(now.getUTCDate()).padStart(2, '0');
    const rand = crypto.randomBytes(3).toString('hex').toUpperCase();
    return `${prefix}-${y}${m}${d}-${rand}`;
}
export function signAccessToken(payload) {
    const options = {
        expiresIn: env.accessTokenTtlMinutes * 60,
    };
    return jwt.sign({ ...payload, type: 'access' }, env.jwtAccessSecret, options);
}
export function verifyAccessToken(token) {
    const decoded = jwt.verify(token, env.jwtAccessSecret);
    if (!decoded || decoded.type !== 'access' || !decoded.sub) {
        throw new Error('Invalid access token');
    }
    return decoded;
}
//# sourceMappingURL=crypto.js.map