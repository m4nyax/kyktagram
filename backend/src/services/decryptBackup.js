#!/usr/bin/env node
// AES-256-GCM şifreli KYKTagram Telegram yedeğini (.db.enc) çözmek için kurtarma aracı.
// Kullanım: node src/services/decryptBackup.js <yedek.db.enc> [cikti.db]
const fs = require('fs');
const path = require('path');
const config = require('../config');
const { decryptBufferAesGcm } = require('../utils/crypto');

function main() {
  const inPath = process.argv[2];
  if (!inPath) {
    console.error('Kullanım: node src/services/decryptBackup.js <yedek.db.enc> [cikti.db]');
    process.exit(1);
  }
  const outPath = process.argv[3] || inPath.replace(/\.enc$/i, '.decrypted.db');
  const key = process.env.BACKUP_ENCRYPTION_KEY || config.backupEncryptionKey || config.jwtAccessSecret;
  if (!key || key.length < 16) {
    console.error('HATA: BACKUP_ENCRYPTION_KEY (veya JWT_ACCESS_SECRET) ortam değişkeni tanımlı değil.');
    process.exit(1);
  }
  const encBuf = fs.readFileSync(path.resolve(inPath));
  const plain = decryptBufferAesGcm(encBuf, key);
  fs.writeFileSync(path.resolve(outPath), plain);
  console.log(`[OK] Şifre çözüldü: ${outPath} (${Math.round(plain.length / 1024)} KB)`);
}

if (require.main === module) {
  main();
}
