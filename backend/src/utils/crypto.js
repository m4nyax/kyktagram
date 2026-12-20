const crypto = require('crypto');

// Termux ARM64'te sıfır C++ derleme riskiyle 16 MB bellek-zorlu KDF (RFC 7914 scrypt)
const SCRYPT_PARAMS = { N: 16384, r: 8, p: 1, maxmem: 32 * 1024 * 1024 };
const KEY_LEN = 64;

function hashPassword(password) {
  const salt = crypto.randomBytes(16).toString('hex');
  const derived = crypto.scryptSync(String(password), salt, KEY_LEN, SCRYPT_PARAMS).toString('hex');
  return `scrypt$16384$8$1$${salt}$${derived}`;
}

function verifyPassword(password, storedHash) {
  if (!storedHash || !storedHash.startsWith('scrypt$')) return false;
  const parts = storedHash.split('$');
  if (parts.length !== 6) return false;
  const [, nStr, rStr, pStr, salt, expectedHex] = parts;
  const derived = crypto.scryptSync(String(password), salt, KEY_LEN, {
    N: Number(nStr),
    r: Number(rStr),
    p: Number(pStr),
    maxmem: 32 * 1024 * 1024,
  });
  const expected = Buffer.from(expectedHex, 'hex');
  if (derived.length !== expected.length) return false;
  return crypto.timingSafeEqual(derived, expected);
}

function sha256(value) {
  return crypto.createHash('sha256').update(String(value)).digest('hex');
}

function randomCode(length = 6) {
  let out = '';
  for (let i = 0; i < length; i += 1) {
    out += crypto.randomInt(0, 10).toString();
  }
  return out;
}

function randomToken(bytes = 24) {
  return crypto.randomBytes(bytes).toString('hex');
}

function generateId(prefix = '') {
  const raw = crypto.randomUUID().replace(/-/g, '');
  return prefix ? `${prefix}_${raw.slice(0, 20)}` : raw;
}

// AES-256-GCM kimlik doğrulamalı dosya/yedek şifreleme (format: KTGENC1\0 + 16B salt + 12B iv + 16B tag + ciphertext)
const ENC_MAGIC = Buffer.from('KTGENC1\0', 'ascii');

function encryptBufferAesGcm(plainBuf, passphrase) {
  if (!passphrase || String(passphrase).length < 16) {
    throw new Error('Yedek şifreleme anahtarı en az 16 karakter olmalıdır.');
  }
  const salt = crypto.randomBytes(16);
  const iv = crypto.randomBytes(12);
  const key = crypto.scryptSync(String(passphrase), salt, 32, SCRYPT_PARAMS);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const encrypted = Buffer.concat([cipher.update(plainBuf), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([ENC_MAGIC, salt, iv, tag, encrypted]);
}

function decryptBufferAesGcm(encBuf, passphrase) {
  if (!Buffer.isBuffer(encBuf) || encBuf.length < ENC_MAGIC.length + 16 + 12 + 16) {
    throw new Error('Geçersiz şifreli yedek dosyası.');
  }
  if (!encBuf.subarray(0, ENC_MAGIC.length).equals(ENC_MAGIC)) {
    throw new Error('Tanınmayan şifreli dosya başlığı.');
  }
  let offset = ENC_MAGIC.length;
  const salt = encBuf.subarray(offset, offset + 16); offset += 16;
  const iv = encBuf.subarray(offset, offset + 12); offset += 12;
  const tag = encBuf.subarray(offset, offset + 16); offset += 16;
  const ciphertext = encBuf.subarray(offset);
  const key = crypto.scryptSync(String(passphrase), salt, 32, SCRYPT_PARAMS);
  const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ciphertext), decipher.final()]);
}

function signMediaPath(relPath, expUnixSec, secret) {
  const clean = String(relPath || '').replace(/^\/+/, '');
  return crypto
    .createHmac('sha256', String(secret))
    .update(`${clean}:${expUnixSec}`)
    .digest('hex')
    .slice(0, 32);
}

function verifyMediaSignature(relPath, expUnixSec, sig, secret) {
  const exp = Number(expUnixSec);
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return false;
  if (!sig || typeof sig !== 'string') return false;
  const expected = signMediaPath(relPath, exp, secret);
  const a = Buffer.from(sig);
  const b = Buffer.from(expected);
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

module.exports = {
  hashPassword,
  verifyPassword,
  sha256,
  randomCode,
  randomToken,
  generateId,
  encryptBufferAesGcm,
  decryptBufferAesGcm,
  signMediaPath,
  verifyMediaSignature,
};
