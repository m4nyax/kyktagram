const fs = require('fs');
const path = require('path');
const sharp = require('sharp');
const config = require('../config');
const { generateId } = require('../utils/crypto');
const { moderateImageBuffer } = require('../moderation/engine');

// Sadece JPEG, PNG ve WebP magic bytes kabul edilir — video kesinlikle reddedilir
function isSupportedImageMagic(buf) {
  if (!Buffer.isBuffer(buf) || buf.length < 12) return false;
  const isJpeg = buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff;
  const isPng =
    buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47;
  const isWebp =
    buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP';
  return isJpeg || isPng || isWebp;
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

async function processAndSaveImage({ buffer, category = 'posts', db }) {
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

  const uploadsLocked = db
    .prepare("SELECT value FROM server_settings WHERE key = 'uploads_locked'")
    .get();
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

  const quality =
    stats.level === 'AGGRESSIVE'
      ? config.storage.aggressiveWebpQuality
      : config.storage.targetWebpQuality;

  // Görsel +18 ön tarama
  const nsfwResult = await moderateImageBuffer(sharp, buffer);

  const subDir = path.join(config.paths.mediaDir, category);
  fs.mkdirSync(subDir, { recursive: true });

  const id = generateId('img');
  const mainFile = `${id}.webp`;
  const thumbFile = `${id}_thumb.webp`;
  const mainPath = path.join(subDir, mainFile);
  const thumbPath = path.join(subDir, thumbFile);

  // EXIF/GPS otomatik temizlenir (.rotate() yönü düzeltir, withMetadata() çağrılmaz)
  const mainInfo = await sharp(buffer)
    .rotate()
    .resize({
      width: config.storage.maxDimensionPx,
      height: config.storage.maxDimensionPx,
      fit: 'inside',
      withoutEnlargement: true,
    })
    .webp({ quality, effort: 4 })
    .toFile(mainPath);

  await sharp(buffer)
    .rotate()
    .resize({
      width: config.storage.thumbDimensionPx,
      height: config.storage.thumbDimensionPx,
      fit: 'inside',
      withoutEnlargement: true,
    })
    .webp({ quality: Math.max(60, quality - 8), effort: 3 })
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
  safeUnlink,
};
