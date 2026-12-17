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

module.exports = {
  hashPassword,
  verifyPassword,
  sha256,
  randomCode,
  randomToken,
  generateId,
};
