const fs = require('fs');
const path = require('path');
const config = require('../config');
const { generateId } = require('../utils/crypto');
const { moderateImageBuffer } = require('../moderation/engine');

let sharp = null;
try {
  sharp = require('sharp');
  if (sharp && typeof sharp.concurrency === 'function') sharp.concurrency(1);
  if (sharp && typeof sharp.cache === 'function') sharp.cache(false);
} catch {
  sharp = null;
}

function isSupportedImageMagic(buf) {
  if (!Buffer.isBuffer(buf) || buf.length < 12) return false;
  const isJpeg = buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff;
  const isPng = buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47;
  const isWebp = buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP';
  return isJpeg || isPng || isWebp;
}

function detectExt(buf) {
  if (buf[0] === 0x89 && buf[1] === 0x50) return 'png';
  if (buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP') return 'webp';
  return 'jpg';
}

// Sharp yüklü olmadığında dahi JPEG fotoğraflardan GPS/EXIF/XMP/yorum meta verilerini temizler
function stripJpegMetadata(buf) {
  if (!Buffer.isBuffer(buf) || buf.length < 4 || buf[0] !== 0xff || buf[1] !== 0xd8) {
    return buf;
  }
  const chunks = [buf.subarray(0, 2)]; // SOI
  let offset = 2;
  while (offset + 4 <= buf.length) {
    if (buf[offset] !== 0xff) {
      chunks.push(buf.subarray(offset));
      break;
    }
    const marker = buf[offset + 1];
    // SOS (0xDA) -> kalan tüm piksel akışını koru
    if (marker === 0xda) {
      chunks.push(buf.subarray(offset));
      break;
    }
    // EOI (0xD9) veya uzunluksuz işaretçiler
    if (marker === 0xd9 || (marker >= 0xd0 && marker <= 0xd7) || marker === 0x01) {
      chunks.push(buf.subarray(offset, offset + 2));
      offset += 2;
      continue;
    }
    const segLen = buf.readUInt16BE(offset + 2);
    if (segLen < 2 || offset + 2 + segLen > buf.length) {
      chunks.push(buf.subarray(offset));
      break;
    }
    // APP1..APP15 (0xE1..0xEF: EXIF/GPS/XMP/IPTC) ve COM (0xFE) bloklarını soy; APP0 (JFIF) koru
    const isSensitiveMeta = (marker >= 0xe1 && marker <= 0xef) || marker === 0xfe;
    if (!isSensitiveMeta) {
      chunks.push(buf.subarray(offset, offset + 2 + segLen));
    }
    offset += 2 + segLen;
  }
  return Buffer.concat(chunks);
}

function getDirectorySizeBytes(dirPath) {
  if (!fs.existsSync(dirPath)) return 0;
  let total = 0;
  const entries = fs.readdirSync(dirPath, { withFileTypes: true });
  for (const e of entries) {
    const full = path.join(dirPath, e.name);
    if (e.isDirectory()) {
      total += getDirectorySizeBytes(full);
    } else if (e.isFile()) {
      try {
        total += fs.statSync(full).size;
      } catch {}
    }
  }
  return total;
}

function getStorageStats() {
  const usedBytes = getDirectorySizeBytes(config.paths.dataDir);
  const quotaBytes = config.storage.quotaGb * 1024 * 1024 * 1024;
  const usedPercent = Number(((usedBytes / quotaBytes) * 100).toFixed(2));
  let level = 'OK';
  if (usedPercent >= config.storage.criticalPercent) level = 'CRITICAL';
  else if (usedPercent >= config.storage.aggressivePercent) level = 'AGGRESSIVE';
  else if (usedPercent >= config.storage.warnPercent) level = 'WARNING';

  return {
    usedBytes,
    usedMb: Number((usedBytes / (1024 * 1024)).toFixed(2)),
    quotaGb: config.storage.quotaGb,
    usedPercent,
    level,
  };
}

async function processAndSaveImage({ buffer, category = 'posts', db, maxDimOverride = null, qualityOverride = null }) {
  if (!isSupportedImageMagic(buffer)) {
    const err = new Error('Yalnızca JPEG, PNG veya WebP fotoğraf yüklenebilir (video desteklenmez).');
    err.statusCode = 400;
    throw err;
  }

  if (buffer.length > config.storage.maxImageBytes) {
    const err = new Error('Fotoğraf ham boyutu 8 MB sınırını aşıyor.');
    err.statusCode = 413;
    throw err;
  }

  const uploadsLocked = db.prepare("SELECT value FROM server_settings WHERE key = 'uploads_locked'").get();
  if (uploadsLocked && uploadsLocked.value === 'true') {
    const err = new Error('Disk kotası kritik seviyede olduğu için yeni fotoğraf yüklemesi geçici olarak kilitlendi.');
    err.statusCode = 507;
    throw err;
  }

  const stats = getStorageStats();
  if (stats.level === 'CRITICAL') {
    const err = new Error('Sunucu disk kotası kritik eşiğe (%92) ulaştı.');
    err.statusCode = 507;
    throw err;
  }

  const subDir = path.join(config.paths.mediaDir, category);
  fs.mkdirSync(subDir, { recursive: true });
  const id = generateId('img');

  if (!sharp) {
    const ext = detectExt(buffer);
    const cleaned = ext === 'jpg' ? stripJpegMetadata(buffer) : buffer;
    const mainFile = `${id}.${ext}`;
    const mainPath = path.join(subDir, mainFile);
    fs.writeFileSync(mainPath, cleaned);
    return {
      id,
      filePath: mainPath,
      thumbPath: mainPath,
      url: `/media/${category}/${mainFile}`,
      thumbUrl: `/media/${category}/${mainFile}`,
      sizeBytes: cleaned.length,
      nsfwResult: { action: 'ALLOW', riskScore: 0, reasons: [] },
    };
  }

  const quality =
    qualityOverride ||
    (stats.level === 'AGGRESSIVE' ? config.storage.aggressiveWebpQuality : config.storage.targetWebpQuality);
  const maxDim = maxDimOverride || config.storage.maxDimensionPx;

  const nsfwResult = await moderateImageBuffer(sharp, buffer);

  const mainFile = `${id}.webp`;
  const thumbFile = `${id}_thumb.webp`;
  const mainPath = path.join(subDir, mainFile);
  const thumbPath = path.join(subDir, thumbFile);

  const mainInfo = await sharp(buffer)
    .rotate()
    .resize({ width: maxDim, height: maxDim, fit: 'inside', withoutEnlargement: true })
    .webp({ quality, effort: 4 })
    .toFile(mainPath);

  await sharp(buffer)
    .rotate()
    .resize({
      width: Math.min(maxDim, config.storage.thumbDimensionPx),
      height: Math.min(maxDim, config.storage.thumbDimensionPx),
      fit: 'inside',
      withoutEnlargement: true,
    })
    .webp({ quality: Math.max(55, quality - 8), effort: 3 })
    .toFile(thumbPath);

  return {
    id,
    filePath: mainPath,
    thumbPath,
    url: `/media/${category}/${mainFile}`,
    thumbUrl: `/media/${category}/${thumbFile}`,
    sizeBytes: mainInfo.size,
    nsfwResult,
  };
}

// Profil fotoğrafı için agresif 400x400 WebP sıkıştırma
async function processAndSaveAvatar({ buffer, db }) {
  return processAndSaveImage({
    buffer,
    category: 'avatars',
    db,
    maxDimOverride: 400,
    qualityOverride: 72,
  });
}

function safeUnlink(filePath) {
  if (!filePath) return;
  try {
    if (fs.existsSync(filePath)) fs.unlinkSync(filePath);
  } catch {}
}

module.exports = {
  isSupportedImageMagic,
  getStorageStats,
  processAndSaveImage,
  processAndSaveAvatar,
  safeUnlink,
};
