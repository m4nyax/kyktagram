/**
 * KYKTagram v5.1.0 — Tamamen Yerel Türkçe NLP Motoru (Profil A · 0 TL · <5 MB RAM)
 * - 2-baytlı İ/i + I/ı hatasız normalizasyon
 * - 120+ günlük öğrenci yazım hatası / argo / kısaltma onarımı
 * - Çok geçişli Türkçe ek/kök indirgeyici (multi-pass stemmer)
 * - 3-gram (trigram) yazım hatası toleranslı benzerlik
 * - Çoklu soru / bağlaç ayırıcı
 */

const SLANG_AND_TYPO_MAP = new Map([
  // Günlük konuşma & kısaltmalar
  ['noluyo', 'ne oluyor'],
  ['noluyor', 'ne oluyor'],
  ['nolcak', 'ne olacak'],
  ['napcam', 'ne yapacagim'],
  ['napicam', 'ne yapacagim'],
  ['napmaliyim', 'ne yapmaliyim'],
  ['nasil', 'nasil'],
  ['nasl', 'nasil'],
  ['nsl', 'nasil'],
  ['kacda', 'kacta'],
  ['kacta', 'kacta'],
  ['kac', 'kac'],
  ['varmi', 'var mi'],
  ['yokmu', 'yok mu'],
  ['olurmu', 'olur mu'],
  ['oluyomu', 'oluyor mu'],
  ['gidebilirmiyim', 'gidebilir miyim'],
  ['alabilirmiyim', 'alabilir miyim'],
  ['veriyomu', 'veriyor mu'],
  ['acikmi', 'acik mi'],
  ['kapalimi', 'kapali mi'],
  ['bide', 'bir de'],
  ['bi', 'bir'],
  ['bisey', 'bir sey'],
  ['biseyler', 'bir seyler'],
  ['hersey', 'her sey'],
  ['suan', 'su an'],
  ['bugun', 'bugun'],
  ['yarin', 'yarin'],
  ['aksam', 'aksam'],
  ['sabah', 'sabah'],
  ['gece', 'gece'],
  ['haftasonu', 'hafta sonu'],
  ['haftaici', 'hafta ici'],
  // Yemekhane yazım hataları
  ['yemekne', 'yemekhane'],
  ['yemekane', 'yemekhane'],
  ['ymkhane', 'yemekhane'],
  ['ymk', 'yemek'],
  ['kahvalti', 'kahvalti'],
  ['kahfalti', 'kahvalti'],
  ['kvlti', 'kahvalti'],
  ['menu', 'menu'],
  ['mnu', 'menu'],
  ['yemekte', 'yemek'],
  ['yemekler', 'yemek'],
  // Çamaşırhane yazım hataları
  ['cmasir', 'camasir'],
  ['camasir', 'camasir'],
  ['camasirne', 'camasirhane'],
  ['camasirane', 'camasirhane'],
  ['cmasirhane', 'camasirhane'],
  ['makina', 'makine'],
  ['makinasi', 'makine'],
  ['kurutma', 'kurutma'],
  ['kurutucu', 'kurutma'],
  ['randevu', 'randevu'],
  ['randvu', 'randevu'],
  ['sira', 'sira'],
  ['sirasi', 'sira'],
  ['kotam', 'kota'],
  ['hakkim', 'hak'],
  ['qr', 'qr'],
  ['karekod', 'qr'],
  // Ulaşım yazım hataları
  ['otobs', 'otobus'],
  ['otobus', 'otobus'],
  ['otobusu', 'otobus'],
  ['dolmus', 'dolmus'],
  ['minibus', 'dolmus'],
  ['servis', 'servis'],
  ['ring', 'ring'],
  ['kampus', 'kampus'],
  ['agakoy', 'agakoy'],
  ['comu', 'comu'],
  ['biga', 'biga'],
  ['otogar', 'otogar'],
  ['terminale', 'otogar'],
  // Yurt kuralları / izin
  ['izn', 'izin'],
  ['iznim', 'izin'],
  ['evizni', 'ev izni'],
  ['geckaldim', 'gec kaldim'],
  ['geckalirsam', 'gec kalirsam'],
  ['kalrsam', 'kalirsam'],
  ['gecersek', 'gec kalma'],
  ['11i', '23:00 gece giris'],
  ['11de', '23:00 gece giris'],
  ['23ten', '23:00'],
  ['23te', '23:00'],
  ['yoklama', 'yoklama'],
  ['parmakizi', 'parmak izi'],
  ['misafir', 'misafir'],
  ['arkadasim', 'misafir'],
  ['disiplin', 'disiplin'],
  ['ceza', 'ceza'],
  ['tutanak', 'tutanak'],
  // Teknik arıza
  ['ariza', 'ariza'],
  ['arza', 'ariza'],
  ['bozk', 'bozuk'],
  ['bozuldu', 'bozuk'],
  ['calismiyor', 'bozuk'],
  ['calismiyo', 'bozuk'],
  ['yanmiyor', 'bozuk'],
  ['yanmiyo', 'bozuk'],
  ['akiyor', 'su sizintisi'],
  ['akiyo', 'su sizintisi'],
  ['priz', 'priz'],
  ['lamba', 'lamba'],
  ['ampul', 'lamba'],
  ['kalorifer', 'isitma'],
  ['petek', 'isitma'],
  ['sicaksu', 'sicak su'],
  ['wifi', 'wifi'],
  ['vayfay', 'wifi'],
  ['int', 'internet'],
  ['net', 'internet'],
  ['gsbwifi', 'wifi'],
  ['cekmiyor', 'cekmiyor'],
  ['cekmiyo', 'cekmiyor'],
  ['kopuyor', 'kopuyor'],
  ['kopuyo', 'kopuyor'],
  // Burs / kredi / ücret
  ['kyk', 'kyk'],
  ['gsb', 'gsb'],
  ['burs', 'burs'],
  ['kredi', 'kredi'],
  ['depozito', 'depozito'],
  ['ucret', 'ucret'],
  ['aidat', 'ucret'],
  ['kira', 'ucret'],
  ['ziraat', 'ziraat'],
  ['odeme', 'odeme'],
  ['edevlet', 'edevlet'],
  // Sağlık & acil
  ['hastane', 'hastane'],
  ['eczane', 'eczane'],
  ['ambulans', '112'],
  ['acil', 'acil'],
  ['yangin', 'yangin'],
  ['deprem', 'deprem'],
  // Esnaf / sosyal
  ['indirim', 'indirim'],
  ['kupon', 'kupon'],
  ['esnaf', 'esnaf'],
  ['kutuphane', 'kutuphane'],
  ['etut', 'etut'],
  ['turnuva', 'turnuva'],
  ['duyuru', 'duyuru'],
  ['anket', 'anket'],
  ['yogunluk', 'yogunluk'],
  ['kalabalik', 'yogunluk'],
]);

const STOP_WORDS = new Set([
  've', 'veya', 'ile', 'icin', 'ama', 'fakat', 'ancak', 'bir', 'bu', 'su', 'o',
  'da', 'de', 'ki', 'mi', 'mu', 'mı', 'mü', 'ya', 'yani', 'abi', 'hocam', 'merhaba',
  'selam', 'lutfen', 'acaba', 'ben', 'benim', 'bana', 'biz', 'bizim', 'sen', 'siz',
  'var', 'yok', 'miyim', 'muyum', 'misin', 'nedir', 'neler', 'nasil', 'ne', 'kadar',
  'olan', 'olarak', 'gibi', 'daha', 'cok', 'az', 'en', 'ise', 'de', 'da', 'birde', 'oluyor', 'olacak', 'yapacagim', 'yapmaliyim', 'sey', 'seyler',
]);

// Uzun ekten kısa eke sıralı ASCII-normalize Türkçe çekim/yapım ekleri
const TURKISH_SUFFIXES = [
  'lerimizden', 'larimizdan', 'lerinizden', 'larinizdan',
  'lerinden', 'larindan', 'lerimizde', 'larimizda',
  'lerimiz', 'larimiz', 'leriniz', 'lariniz',
  'dakiler', 'dekiler', 'takiler', 'tekiler',
  'yorum', 'iyoruz', 'uyoruz', 'iyorsun', 'uyorsun',
  'ebilir', 'abilir', 'iyorum', 'uyorum', 'iyorum',
  'lerden', 'lardan', 'lerine', 'larina', 'lerini', 'larini',
  'lerinde', 'larinda', 'imizde', 'imizda', 'inizde', 'inizda',
  'inden', 'indan', 'unden', 'undan', 'sinden', 'sindan',
  'lerde', 'larda', 'lerin', 'larin', 'lere', 'lara',
  'leri', 'lari', 'imiz', 'imiz', 'iniz', 'iniz',
  'nden', 'ndan', 'sine', 'sina', 'sini', 'sini',
  'deki', 'daki', 'teki', 'taki', 'yken', 'iken',
  'iyor', 'uyor', 'acak', 'ecek', 'mis', 'mus',
  'ler', 'lar', 'den', 'dan', 'ten', 'tan',
  'nin', 'nin', 'nun', 'nun', 'sin', 'sin',
  'de', 'da', 'te', 'ta', 'in', 'un', 'im', 'um', 'ci', 'cu', 'li', 'lu',
];

/**
 * 2-baytlı İ/i ve I/ı hatasız Türkçe normalleştirme.
 * "İzin" -> "izin", "Işık" -> "isik", "Çamaşırhane" -> "camasirhane"
 */
function normalizeTr(text) {
  return String(text || '')
    .replace(/İ/g, 'i')
    .replace(/I/g, 'ı')
    .toLowerCase()
    .replace(/\u0307/g, '') // combining dot above temizliği
    .replace(/ç/g, 'c')
    .replace(/ğ/g, 'g')
    .replace(/ı/g, 'i')
    .replace(/ö/g, 'o')
    .replace(/ş/g, 's')
    .replace(/ü/g, 'u')
    .replace(/['’`"“”]/g, ' ')
    .replace(/[^a-z0-9:\s?]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function stemTrWord(word) {
  let w = String(word || '');
  if (w.length <= 3) return w;
  for (let pass = 0; pass < 3; pass++) {
    let changed = false;
    for (const suf of TURKISH_SUFFIXES) {
      if (w.length - suf.length >= 3 && w.endsWith(suf)) {
        w = w.slice(0, w.length - suf.length);
        changed = true;
        break;
      }
    }
    if (!changed) break;
  }
  return w;
}

function tokenizeAndNormalize(text) {
  const norm = normalizeTr(text).replace(/\?/g, ' ');
  const rawTokens = norm.split(/\s+/).filter(Boolean);
  const repaired = [];
  for (const t of rawTokens) {
    const mapped = SLANG_AND_TYPO_MAP.get(t);
    if (mapped) {
      repaired.push(...mapped.split(' '));
    } else {
      repaired.push(t);
    }
  }
  const tokens = [];
  const stems = [];
  for (const t of repaired) {
    if (t.length < 2 || STOP_WORDS.has(t)) continue;
    tokens.push(t);
    stems.push(stemTrWord(t));
  }
  return {
    normalized: repaired.join(' '),
    tokens: [...new Set(tokens)],
    stems: [...new Set(stems)],
  };
}

function trigrams(str) {
  const s = `  ${str} `;
  const set = new Set();
  for (let i = 0; i <= s.length - 3; i++) {
    set.add(s.slice(i, i + 3));
  }
  return set;
}

function trigramDice(a, b) {
  if (!a || !b) return 0;
  const ta = trigrams(a);
  const tb = trigrams(b);
  if (!ta.size || !tb.size) return 0;
  let inter = 0;
  for (const g of ta) {
    if (tb.has(g)) inter++;
  }
  return (2 * inter) / (ta.size + tb.size);
}

/**
 * Birleşik soruları alt cümlelere ayırır ("akşam 11i geçersek noluyo bi de yarın çamaşır sıram var mı")
 */
function splitClauses(rawQuery) {
  const clean = String(rawQuery || '').trim();
  if (!clean) return [];
  const parts = clean
    .split(/\s*(?:\?+|\bbi\s+de\b|\bbir\s+de\b|\bayrıca\b|\bayrica\b|\bpeki\s+ya\b|\bve\s+ayrıca\b|\bve\s+ayrica\b)\s*/i)
    .map((p) => p.trim())
    .filter((p) => p.length >= 4);
  return parts.length > 1 ? parts.slice(0, 3) : [clean];
}

function buildFtsQuery(tokens, stems) {
  const terms = [...new Set([...tokens, ...stems])]
    .map((t) => t.replace(/[^a-z0-9]/g, ''))
    .filter((t) => t.length >= 2)
    .slice(0, 12);
  if (!terms.length) return '';
  return terms.map((t) => `${t}*`).join(' OR ');
}

module.exports = {
  normalizeTr,
  stemTrWord,
  tokenizeAndNormalize,
  trigramDice,
  splitClauses,
  buildFtsQuery,
  SLANG_AND_TYPO_MAP,
};
