const { sha256 } = require('../utils/crypto');

// Türkçe argo/küfür kökleri (normalleştirilmiş ASCII karşılıkları)
const PROFANITY_ROOTS = [
  'amk', 'aq', 'amq', 'orospu', 'oruspu', 'oç', 'oc', 'siktir', 'sikim', 'sikeyim',
  'sikik', 'sikerim', 'yarrak', 'yarak', 'göt', 'gotveren', 'ibne', 'puşt', 'pust',
  'pezevenk', 'kahpe', 'piç', 'pic', 'ananı', 'anani', 'bacini', 'bacını', 'mk',
  'amına', 'amina', 'amcik', 'amcık', 'dalyarak', 'gavat', 'şerefsiz', 'serefsiz',
  'haysiyetsiz', 'gerizekali', 'aptal', 'salak', 'malmısın', 'sg', 's.g', 'mk.',
];

const NSFW_KEYWORDS = [
  'porno', 'porn', 'xxx', 'onlyfans', 'nude', 'çıplak', 'ciplak', 'seks', 'sex',
  'escort', 'eskort', 'masaj salonu', 'yetişkin', 'yetiskin icerik', 'erotik',
  'fuhuş', 'fuhus', 'swinger', 'cams', 'strip',
];

const AD_KEYWORDS = [
  'reklam', 'sponsor', 'sponsorlu', 'indirim kodu', 'kupon kodu', 'kampanya',
  'referans kodu', 'davet kodu', 'bahis', 'casino', 'deneme bonusu', 'slot',
  'iddaa tahmin', 'vip grup', 'kazanç fırsatı', 'ek gelir', 'takipçi sat',
  'abone sat', 'kanalima abone', 'kanalıma abone', 'link bioda', 'profilimdeki link',
];

const SOCIAL_REDIRECT_PATTERNS = [
  /\b(ig|insta|instagram|snap|snapchat|tg|telegram|wp|whatsapp)\s*[:\-]?\s*@?[a-z0-9._]{3,}/i,
  /\b(insta|instagram|ig|snap|snapchat|tiktok|wp|whatsapp|watsapp|telegram|tele|tg|discord|dc|twitter|x\.com|facebook|fb)\s*[:=\-@]?\s*[a-z0-9._]{2,}/i,
  /\b(t\.me|wa\.me|bit\.ly|tinyurl\.com|linktr\.ee|discord\.gg|youtu\.be)\b/i,
  /(https?:\/\/|www\.)\S+/i,
  /\b[a-z0-9-]{2,}\.(com|net|org|tr|io|co|me|xyz|app|shop|store|site|online|info|tv|gg)\b/i,
  /\b(dm\s*gel|insta\s*ver|numara\s*ver|numaram|wp\s*gel|wpden\s*yaz|watsaptan\s*yaz)\b/i,
];

// Yazıyla gizlenmiş telefon numarası kelimeleri
const TR_NUMBER_WORDS = new Set([
  'sifir', 'bir', 'iki', 'uc', 'dort', 'bes', 'alti', 'yedi', 'sekiz', 'dokuz',
  'on', 'yirmi', 'otuz', 'kirk', 'elli', 'altmis', 'yetmis', 'seksen', 'doksan',
  'yuz', 'bin',
]);

// Kısa süreli tekrar/spam belleği (userId -> [{hash, ts}])
const recentTextCache = new Map();

// PanelTagram üzerinden canlı yönetilen ek yasaklı kelimeler
let customBannedWords = [];

function reloadCustomBannedWords(db) {
  try {
    const rows = db.prepare('SELECT word FROM custom_banned_words').all();
    customBannedWords = rows
      .map((r) => String(r.word || '').trim())
      .filter((w) => w.length >= 2);
  } catch {
    customBannedWords = [];
  }
  return customBannedWords.length;
}

function normalizeTurkish(text) {
  return String(text || '')
    .replace(/İ/g, 'i')
    .replace(/I/g, 'i')
    .toLowerCase()
    .replace(/\u0307/g, '')
    .replace(/ı/g, 'i')
    .replace(/ğ/g, 'g')
    .replace(/ü/g, 'u')
    .replace(/ş/g, 's')
    .replace(/ö/g, 'o')
    .replace(/ç/g, 'c')
    .replace(/0/g, 'o')
    .replace(/1/g, 'i')
    .replace(/3/g, 'e')
    .replace(/4/g, 'a')
    .replace(/5/g, 's')
    .replace(/7/g, 't')
    .replace(/@/g, 'a')
    .replace(/\$/g, 's')
    .replace(/!/g, 'i');
}

function compactText(norm) {
  return norm.replace(/[^a-z0-9]/g, '');
}

function detectPhoneNumber(rawText) {
  const text = String(rawText || '');
  // 1. Rakam bazlı (boşluk, nokta, tire, parantez arasına gizlenmiş)
  const digitsOnly = text.replace(/[^0-9]/g, '');
  if (/(?:90)?0?5\d{9}/.test(digitsOnly)) {
    return true;
  }
  // 05xx veya 5xx ile başlayan dağınık gruplar (en az 10 rakam)
  const grouped = text.match(/(?:\+?90|0)?[\s.\-()]*5[\s.\-()]*\d(?:[\s.\-()]*\d){8}/);
  if (grouped) return true;

  // 2. Yazıyla gizlenmiş telefon ("sıfır beş yüz otuz iki...")
  const normWords = normalizeTurkish(text)
    .replace(/[^a-z\s]/g, ' ')
    .split(/\s+/)
    .filter(Boolean);

  let consecutiveNumWords = 0;
  let maxConsecutive = 0;
  for (const w of normWords) {
    if (TR_NUMBER_WORDS.has(w)) {
      consecutiveNumWords += 1;
      if (consecutiveNumWords > maxConsecutive) maxConsecutive = consecutiveNumWords;
    } else {
      consecutiveNumWords = 0;
    }
  }
  if (maxConsecutive >= 6) return true;

  return false;
}

function detectProfanity(rawText) {
  const norm = normalizeTurkish(rawText);
  const tokens = norm.replace(/[^a-z0-9\s]/g, ' ').split(/\s+/).filter(Boolean);
  const compacted = compactText(norm);

  const hits = [];
  for (const root of PROFANITY_ROOTS) {
    const cleanRoot = compactText(normalizeTurkish(root));
    if (cleanRoot.length <= 2) {
      if (tokens.includes(cleanRoot)) hits.push(root);
    } else if (
      tokens.some((t) => t === cleanRoot || t.startsWith(cleanRoot)) ||
      (cleanRoot.length >= 4 && compacted.includes(cleanRoot))
    ) {
      hits.push(root);
    }
  }
  return [...new Set(hits)];
}

function detectSpam(userId, rawText) {
  if (!userId || !rawText || rawText.trim().length < 4) return false;
  const now = Date.now();
  const h = sha256(compactText(normalizeTurkish(rawText)));
  const list = (recentTextCache.get(userId) || []).filter((x) => now - x.ts < 120000);
  const duplicates = list.filter((x) => x.hash === h).length;
  list.push({ hash: h, ts: now });
  if (recentTextCache.size > 5000 && !recentTextCache.has(userId)) {
    const firstKey = recentTextCache.keys().next().value;
    if (firstKey) recentTextCache.delete(firstKey);
  }
  recentTextCache.set(userId, list.slice(-10));
  if (duplicates >= 2) return true;

  // Aynı karakterin 8+ kez art arda tekrarlanması
  if (/(.)\1{7,}/.test(rawText)) return true;
  return false;
}

function moderateText({ text, userId = null, allowHashtags = true }) {
  const raw = String(text || '').trim();
  if (!raw) {
    return { action: 'ALLOW', riskScore: 0, reasons: [], hashtags: [] };
  }

  const reasons = [];
  let score = 0;

  if (detectPhoneNumber(raw)) {
    reasons.push('PHONE_NUMBER_DETECTED');
    score += 0.9;
  }

  for (const rx of SOCIAL_REDIRECT_PATTERNS) {
    if (rx.test(raw)) {
      reasons.push('LINK_OR_SOCIAL_REDIRECT');
      score += 0.85;
      break;
    }
  }

  const profanityHits = detectProfanity(raw);
  if (profanityHits.length > 0) {
    reasons.push(`PROFANITY:${profanityHits.slice(0, 3).join(',')}`);
    score += 0.85;
  }

  const norm = normalizeTurkish(raw);
  const compactedForNsfw = compactText(norm);
  for (const kw of NSFW_KEYWORDS) {
    const cleanKw = normalizeTurkish(kw);
    const compactKw = compactText(cleanKw);
    if (norm.includes(cleanKw) || (compactKw.length >= 4 && compactedForNsfw.includes(compactKw))) {
      reasons.push('NSFW_TEXT');
      score += 0.95;
      break;
    }
  }

  for (const kw of AD_KEYWORDS) {
    if (norm.includes(normalizeTurkish(kw))) {
      reasons.push('ADVERTISING_DETECTED');
      score += 0.85;
      break;
    }
  }

  const compacted = compactText(norm);
  const tokens = norm.replace(/[^a-z0-9\s]/g, ' ').split(/\s+/).filter(Boolean);
  for (const cw of customBannedWords) {
    const cleanCw = compactText(normalizeTurkish(cw));
    if (!cleanCw) continue;
    const matched = cleanCw.length <= 3
      ? tokens.includes(cleanCw)
      : (tokens.some((t) => t.includes(cleanCw)) || compacted.includes(cleanCw));
    if (matched) {
      reasons.push(`CUSTOM_BANNED_WORD:${cw}`);
      score += 0.9;
      break;
    }
  }

  if (detectSpam(userId, raw)) {
    reasons.push('SPAM_OR_TROLL_PATTERN');
    score += 0.7;
  }

  const clampedScore = Math.min(1, Number(score.toFixed(2)));
  const action = clampedScore >= 0.6 ? 'QUARANTINE' : 'ALLOW';

  return {
    action,
    riskScore: clampedScore,
    reasons,
    hashtags: allowHashtags
      ? [...new Set((raw.match(/#[a-zA-Z0-9_çğıöşüÇĞİÖŞÜ]{2,30}/g) || []).map((h) => h.toLowerCase()))]
      : [],
  };
}

// Eski telefonda düşük RAM (<15 MB) ile çalışan hızlı görsel +18 ön-tarama (YCbCr cilt tonu yoğunluğu)
// Yüksek riskli görselleri doğrudan reddetmek yerine PanelTagram karantinasına düşürür.
async function moderateImageBuffer(sharpInstance, buffer) {
  try {
    const { data, info } = await sharpInstance(buffer)
      .resize(96, 96, { fit: 'cover' })
      .removeAlpha()
      .raw()
      .toBuffer({ resolveWithObject: true });

    let skinPixels = 0;
    const total = info.width * info.height;
    for (let i = 0; i < data.length; i += 3) {
      const r = data[i];
      const g = data[i + 1];
      const b = data[i + 2];
      // Standart YCbCr ten rengi bandı
      const cb = 128 - 0.168736 * r - 0.331264 * g + 0.5 * b;
      const cr = 128 + 0.5 * r - 0.418688 * g - 0.081312 * b;
      if (cb >= 77 && cb <= 127 && cr >= 133 && cr <= 173 && r > 80 && g > 40 && b > 20) {
        skinPixels += 1;
      }
    }

    const skinRatio = skinPixels / Math.max(1, total);
    if (skinRatio >= 0.58) {
      return {
        action: 'QUARANTINE',
        riskScore: Number(Math.min(0.95, skinRatio + 0.2).toFixed(2)),
        reasons: ['NSFW_IMAGE_SKIN_RATIO_HIGH'],
      };
    }
    return { action: 'ALLOW', riskScore: Number((skinRatio * 0.4).toFixed(2)), reasons: [] };
  } catch {
    return { action: 'ALLOW', riskScore: 0, reasons: [] };
  }
}

module.exports = {
  moderateText,
  moderateImageBuffer,
  normalizeTurkish,
  detectPhoneNumber,
  reloadCustomBannedWords,
};
