const { generateId } = require('../utils/crypto');
const { getTurkeyDateKey, nowIso } = require('../utils/time');

const DEFAULT_BICAN_FAQS = [
  {
    category: 'Yemekhane',
    question: 'Yemekhane kahvaltı ve akşam yemeği saatleri kaçta?',
    keywords: ['yemekhane', 'kahvalti', 'aksam', 'yemek', 'saat', 'kacta', 'acik', 'kapali'],
    answer: 'Ahmet Bican Erkek KYK yemekhanesinde kahvaltı genellikle hafta içi 06:30–12:00 (hafta sonu 07:00–12:00), akşam yemeği ise 16:00–22:30 saatleri arasında verilir. Güncel günlük menüyü ve canlı yoğunluğu Menü sekmesinden inceleyebilirsin.',
    actionRoute: 'menu',
    actionLabel: 'Günün Menüsünü Gör',
    priority: 10,
  },
  {
    category: 'Çamaşırhane',
    question: 'Çamaşırhane haftalık kotası kaç ve randevu nasıl alınır?',
    keywords: ['camasir', 'camasirhane', 'kota', 'randevu', 'makine', 'kurutma', 'qr', 'kod'],
    answer: 'Çamaşırhane randevusunu KYKTagram içindeki Çamaşırhane sekmesinden boş periyot ve makine seçerek alabilirsin. Randevu saatinde oluşan 30 saniyelik dinamik QR kodunu veya 6 haneli kodu görevliye okutman yeterlidir.',
    actionRoute: 'laundry',
    actionLabel: 'Çamaşırhaneye Git',
    priority: 10,
  },
  {
    category: 'Ulaşım',
    question: 'Biga merkeze ve ÇOMÜ kampüse otobüs saatleri nedir?',
    keywords: ['otobus', 'ring', 'servis', 'biga', 'kampus', 'dolmus', 'ulasim', 'sefer', 'durak'],
    answer: 'Yurt önünden kalkan Biga merkez ve ÇOMÜ Ağaköy Kampüsü ring sefer saatlerini Otobüs Saatleri ekranından canlı geri sayımla takip edebilirsin. İdare tarafından yapılan anlık sefer değişiklikleri uygulamaya anında yansır.',
    actionRoute: 'shuttle',
    actionLabel: 'Otobüs Saatlerini Aç',
    priority: 10,
  },
  {
    category: 'Yurt Kuralları',
    question: 'Yurda son giriş saati ve izin alma kuralları nedir?',
    keywords: ['giris', 'saat', 'gece', 'izin', 'ev izni', 'gsb', 'yurt', 'kural', '23'],
    answer: 'KYK yurtlarına standart son giriş saati 23:00’tür. Şehir dışına çıkarken GSB Biz uygulaması/e-Devlet üzerinden resmi izin almayı unutma; ayrıca KYKTagram’da "Ev İznindeyim" modunu açarak yurtta olmadığın günlerde yurt içi bildirimleri sessize alabilirsin.',
    actionRoute: 'home_leave',
    actionLabel: 'Ev İznindeyim Modu',
    priority: 9,
  },
  {
    category: 'Teknik Arıza',
    question: 'Odamda priz, su, lamba veya mobilya arızası var, nasıl bildiririm?',
    keywords: ['ariza', 'bozuk', 'priz', 'su', 'tesisat', 'lamba', 'elektrik', 'mobilya', 'dolap', 'isitma', 'kalorifer', 'teknik'],
    answer: 'Arıza Bildir ekranından oda numaranı, kategorini ve istersen fotoğrafını ekleyerek kayıt açabilirsin. Talebin otomatik olarak ilgili Kat & Blok Sorumlusuna, Teknik Bakım Ekibine ve Yurt İdaresine düşer; durum değiştikçe anlık bildirim alırsın.',
    actionRoute: 'tickets',
    actionLabel: 'Arıza Bildir',
    priority: 9,
  },
  {
    category: 'İnternet / Wi-Fi',
    question: 'KYK Wi-Fi (GSB WiFi) bağlantısı ve kotası nasıl kullanılır?',
    keywords: ['wifi', 'internet', 'gsbwifi', 'baglanti', 'sifre', 'kota', 'cekmiyor', 'kopuyor'],
    answer: 'GSB WiFi ağına bağlandıktan sonra wifi.gsb.gov.tr sayfasından e-Devlet/GSB bilgilerinle giriş yapabilirsin. Katında veya odanda genel çekim/altyapı arızası varsa Arıza Bildir ekranından "İnternet/Priz" kategorisiyle kayıt açabilirsin.',
    actionRoute: 'tickets',
    actionLabel: 'İnternet Arızası Bildir',
    priority: 8,
  },
  {
    category: 'Biga Esnaf İndirimleri',
    question: 'Biga öğrenci indirim kuponları nasıl kullanılır?',
    keywords: ['indirim', 'kupon', 'esnaf', 'biga', 'kafe', 'berber', 'kirtasiye', 'lokanta', 'firsat'],
    answer: 'KYKTagram Biga Esnaf İndirimleri ekranından anlaşmalı işletmeyi seçip tek tıkla 30 saniyede bir yenilenen dinamik QR veya 6 haneli kod oluşturabilirsin. İşletme kasasında kodu gösterdiğinde indirimin anında tanımlanır.',
    actionRoute: 'merchants',
    actionLabel: 'Biga Esnaf İndirimleri',
    priority: 9,
  },
  {
    category: 'Akademik & Ders Notları',
    question: 'Bölüm ders notları ve çıkmış sorulara nasıl ulaşırım?',
    keywords: ['not', 'ders', 'vize', 'final', 'cikmis', 'soru', 'sinav', 'bolum', 'pdf'],
    answer: 'Ders Notu & Çıkmış Soru Havuzu sekmesinden kendi bölümünü veya ders adını aratarak arkadaşlarının paylaştığı notlara ulaşabilir, sen de not paylaşarak topluluğa katkı sağlayabilirsin.',
    actionRoute: 'academic_notes',
    actionLabel: 'Ders Notu Havuzu',
    priority: 8,
  },
  {
    category: 'Yurt Adresi & Kargo',
    question: 'Ahmet Bican Erkek KYK tam adresi nedir?',
    keywords: ['adres', 'konum', 'nerede', 'kalafat', 'kargo', 'posta', 'mahalle'],
    answer: 'Ahmet Bican Erkek Öğrenci Yurdu adresi: Kalafat Köyü Merkez Mah. No:241, Biga / Çanakkale. Kargo teslimatlarında ad-soyad, oda numaran ve telefon numaranı eksiksiz yazman önerilir.',
    actionRoute: 'home',
    actionLabel: 'Ana Sayfaya Dön',
    priority: 8,
  },
  {
    category: 'Turnuvalar & Etkinlik',
    question: 'Yurt içi turnuvalara nasıl katılırım?',
    keywords: ['turnuva', 'lig', 'satranc', 'fifa', 'masa tenisi', 'hali saha', 'etkinlik', 'mac'],
    answer: 'Yurt Turnuvaları & Lig Tablosu ekranından aktif turnuvaları görebilir, tek tıkla katılabilir ve canlı puan/fikstür tablosunu takip edebilirsin.',
    actionRoute: 'tournaments',
    actionLabel: 'Turnuvaları Gör',
    priority: 8,
  },
];

function normalizeTr(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/ğ/g, 'g')
    .replace(/ü/g, 'u')
    .replace(/ş/g, 's')
    .replace(/ı/g, 'i')
    .replace(/İ/g, 'i')
    .replace(/ö/g, 'o')
    .replace(/ç/g, 'c')
    .replace(/[^a-z0-9\s]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function stripTrSuffix(token) {
  if (token.length <= 4) return token;
  const suffixes = [
    'larindan', 'lerinden', 'larimiz', 'lerimiz', 'iyorum', 'uyoruz',
    'larda', 'lerde', 'lardan', 'lerden', 'mizin', 'larin', 'lerin',
    'lari', 'leri', 'inda', 'inde', 'ndan', 'nden', 'imda', 'imde',
    'lar', 'ler', 'dan', 'den', 'tan', 'ten', 'nin', 'nin', 'nun',
    'da', 'de', 'ta', 'te', 'im', 'in', 'un', 'ci', 'cu', 'li', 'lu',
  ];
  for (const s of suffixes) {
    if (token.endsWith(s) && token.length - s.length >= 3) {
      return token.slice(0, -s.length);
    }
  }
  return token;
}

function levenshtein(a, b) {
  if (a === b) return 0;
  if (!a.length) return b.length;
  if (!b.length) return a.length;
  const dp = Array.from({ length: a.length + 1 }, (_, i) => [i]);
  for (let j = 0; j <= b.length; j++) dp[0][j] = j;
  for (let i = 1; i <= a.length; i++) {
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      dp[i][j] = Math.min(dp[i - 1][j] + 1, dp[i][j - 1] + 1, dp[i - 1][j - 1] + cost);
    }
  }
  return dp[a.length][b.length];
}

function tokenMatches(queryToken, keyword) {
  if (queryToken === keyword) return 1.0;
  if (queryToken.length >= 4 && (queryToken.includes(keyword) || keyword.includes(queryToken))) return 0.85;
  const stemQ = stripTrSuffix(queryToken);
  const stemK = stripTrSuffix(keyword);
  if (stemQ === stemK) return 0.92;
  if (stemQ.length >= 4 && stemK.length >= 4 && levenshtein(stemQ, stemK) <= 1) return 0.8;
  if (stemQ.length >= 6 && stemK.length >= 6 && levenshtein(stemQ, stemK) <= 2) return 0.65;
  return 0;
}

function hasAnyKeyword(tokens, keywords) {
  for (const qt of tokens) {
    for (const kw of keywords) {
      if (tokenMatches(qt, kw) >= 0.78) return true;
    }
  }
  return false;
}

function ensureDefaultBicanFaqs(db) {
  const cnt = db.prepare('SELECT COUNT(*) AS c FROM bican_ai_faq').get().c;
  if (cnt > 0) return;
  const now = nowIso();
  const stmt = db.prepare(`
    INSERT INTO bican_ai_faq (id, category, question, keywords_json, answer, action_route, action_label, priority, hit_count, is_active, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 1, ?, ?)
  `);
  for (const f of DEFAULT_BICAN_FAQS) {
    stmt.run(
      generateId('faq'),
      f.category,
      f.question,
      JSON.stringify(f.keywords),
      f.answer,
      f.actionRoute,
      f.actionLabel,
      f.priority,
      now,
      now
    );
  }
}

function queryLiveBicanIntent(db, userId, normText, tokens) {
  const today = getTurkeyDateKey();

  // 1. Canlı Acil Durum / Kesinti Sorgusu
  if (hasAnyKeyword(tokens, ['kesinti', 'kesik', 'acil', 'sular', 'elektrikler'])) {
    const active = db.prepare('SELECT alert_type, title, body, created_at FROM emergency_broadcasts WHERE is_active = 1 ORDER BY created_at DESC LIMIT 3').all();
    if (active.length > 0) {
      const lines = active.map((a) => `• ${a.title}: ${a.body}`).join('\n');
      return {
        intent: 'LIVE_EMERGENCY',
        confidence: 0.96,
        answer: `Şu an yurtta aktif ${active.length} kesinti/acil duyuru bulunuyor:\n${lines}`,
        actions: [{ route: 'announcements', label: 'Duyuruları Gör' }, { route: 'tickets', label: 'Arıza Bildir' }],
      };
    }
    return {
      intent: 'LIVE_EMERGENCY',
      confidence: 0.9,
      answer: 'Şu an Ahmet Bican Erkek KYK için kayıtlı aktif bir su, elektrik, ısıtma veya internet kesintisi görünmüyor. Kendi odanda veya katında bir sorun varsa hemen Arıza Bildir kaydı açabilirsin.',
      actions: [{ route: 'tickets', label: 'Arıza Bildir' }],
    };
  }

  // 2. Canlı Yemek Menüsü (Bugün / Yarın + Yıldız + Yiyeceğim Sayacı)
  if (hasAnyKeyword(tokens, ['menu', 'yemek', 'kahvalti', 'aksam', 'corba', 'ne var', 'yemekhane'])) {
    const isTomorrow = hasAnyKeyword(tokens, ['yarin', 'yarinki']);
    const targetDate = isTomorrow
      ? new Date(Date.now() + (24 + 3) * 3600 * 1000).toISOString().slice(0, 10)
      : today;
    const row = db.prepare('SELECT breakfast_json, dinner_json, breakfast_kcal, dinner_kcal FROM daily_menus WHERE menu_date = ?').get(targetDate);
    if (row) {
      const bf = JSON.parse(row.breakfast_json || '[]');
      const dn = JSON.parse(row.dinner_json || '[]');
      const rating = db.prepare('SELECT COUNT(*) AS c, ROUND(AVG(rating), 1) AS avg FROM menu_ratings WHERE menu_date = ?').get(targetDate);
      const eatCount = db.prepare('SELECT COUNT(*) AS c FROM meal_attendance_votes WHERE menu_date = ? AND will_eat = 1').get(targetDate)?.c || 0;
      const dayLabel = isTomorrow ? 'Yarının' : 'Bugünün';
      const parts = [
        `${dayLabel} (${targetDate}) yemek menüsü:`,
        `• Kahvaltı: ${bf.length ? bf.join(', ') : 'Henüz girilmedi'}${row.breakfast_kcal ? ` (${row.breakfast_kcal})` : ''}`,
        `• Akşam: ${dn.length ? dn.join(', ') : 'Henüz girilmedi'}${row.dinner_kcal ? ` (${row.dinner_kcal})` : ''}`,
      ];
      if (rating && rating.c > 0) parts.push(`• Öğrenci Puanı: ★ ${rating.avg}/5 (${rating.c} oy)`);
      if (eatCount > 0) parts.push(`• "Bugün Yiyeceğim" diyenler: ${eatCount} öğrenci`);
      return {
        intent: 'LIVE_MENU',
        confidence: 0.96,
        answer: parts.join('\n'),
        actions: [{ route: 'menu', label: 'Menüye & Oylamaya Git' }],
      };
    }
  }

  // 3. Canlı Otobüs / Ring Saatleri (Şu andan sonraki ilk seferler)
  if (hasAnyKeyword(tokens, ['otobus', 'ring', 'servis', 'sefer', 'dolmus', 'kampus', 'ulasim', 'durak'])) {
    const schedules = db.prepare('SELECT id, route_name AS title, direction, departure_times_json AS times_json FROM shuttle_routes WHERE is_active = 1 ORDER BY sort_order ASC, id ASC').all();
    if (schedules.length > 0) {
      const trNow = new Date(Date.now() + 3 * 3600 * 1000);
      const nowMin = trNow.getUTCHours() * 60 + trNow.getUTCMinutes();
      const lines = [];
      for (const s of schedules.slice(0, 4)) {
        let times = [];
        try { times = JSON.parse(s.times_json || '[]'); } catch (_) {}
        const upcoming = times
          .map((t) => {
            const [hh, mm] = String(t).split(':').map(Number);
            return { raw: String(t), min: (hh || 0) * 60 + (mm || 0) };
          })
          .filter((x) => !Number.isNaN(x.min) && x.min >= nowMin)
          .sort((a, b) => a.min - b.min)
          .slice(0, 3);
        if (upcoming.length > 0) {
          const diff = upcoming[0].min - nowMin;
          lines.push(`• ${s.title}: Sıradaki ${upcoming[0].raw} (${diff} dk sonra) — sonraki: ${upcoming.slice(1).map((x) => x.raw).join(', ') || 'son sefer'}`);
        } else if (times.length > 0) {
          lines.push(`• ${s.title}: Bugünkü seferler tamamlandı (ilk yarın ${times[0]})`);
        }
      }
      if (lines.length > 0) {
        return {
          intent: 'LIVE_SHUTTLE',
          confidence: 0.96,
          answer: `Canlı otobüs / ring durumu:\n${lines.join('\n')}`,
          actions: [{ route: 'shuttle', label: 'Tüm Otobüs Saatleri' }],
        };
      }
    }
  }

  // 4. Canlı Çamaşırhane Makine & Kota Durumu
  if (hasAnyKeyword(tokens, ['camasir', 'camasirhane', 'makine', 'bos makine', 'kurutma', 'randevu', 'kota'])) {
    const machines = db.prepare('SELECT kind AS machine_type, status, is_out_of_order FROM laundry_machines').all();
    const freeWash = machines.filter((m) => m.machine_type === 'WASHER' && m.status === 'FREE' && !m.is_out_of_order).length;
    const totalWash = machines.filter((m) => m.machine_type === 'WASHER' && !m.is_out_of_order).length;
    const freeDry = machines.filter((m) => m.machine_type === 'DRYER' && m.status === 'FREE' && !m.is_out_of_order).length;
    const totalDry = machines.filter((m) => m.machine_type === 'DRYER' && !m.is_out_of_order).length;
    const myUpcoming = userId
      ? db.prepare("SELECT booking_date, start_time, end_time, status FROM laundry_bookings WHERE user_id = ? AND booking_date >= ? AND status IN ('BOOKED','WASHING','DRYING') ORDER BY booking_date ASC, start_time ASC LIMIT 1").get(userId, today)
      : null;

    const lines = [
      `Canlı çamaşırhane durumu:`,
      `• Çamaşır Makinesi: ${freeWash}/${totalWash} boş`,
      `• Kurutma Makinesi: ${freeDry}/${totalDry} boş`,
    ];
    if (myUpcoming) {
      lines.push(`• Yaklaşan randevun: ${myUpcoming.booking_date} ${myUpcoming.start_time}–${myUpcoming.end_time} (Durum: ${myUpcoming.status})`);
    }
    return {
      intent: 'LIVE_LAUNDRY',
      confidence: 0.95,
      answer: lines.join('\n'),
      actions: [{ route: 'laundry', label: 'Çamaşırhane & Yoğunluk' }],
    };
  }

  // 5. Kullanıcının Kendi Arıza Kayıtları
  if (userId && hasAnyKeyword(tokens, ['arizam', 'talebim', 'kaydim', 'ariza durum', 'ne oldu'])) {
    const myTickets = db.prepare('SELECT room_no, category, title, status, admin_note FROM maintenance_tickets WHERE user_id = ? ORDER BY created_at DESC LIMIT 3').all(userId);
    const labels = { OPEN: 'Yeni', NEW: 'Yeni', REVIEWING: 'İnceleniyor', IN_PROGRESS: 'İşlemde', WAITING_PARTS: 'Parça Bekliyor', RESOLVED: 'Çözüldü', REJECTED: 'Reddedildi' };
    if (myTickets.length > 0) {
      const lines = myTickets.map((t) => `• Oda ${t.room_no} (${t.category}): "${t.title}" → ${labels[t.status] || t.status}${t.admin_note ? ` (${t.admin_note})` : ''}`);
      return {
        intent: 'LIVE_MY_TICKETS',
        confidence: 0.95,
        answer: `Son arıza kayıtlarının canlı durumu:\n${lines.join('\n')}`,
        actions: [{ route: 'tickets', label: 'Arıza Kayıtlarım' }],
      };
    }
  }

  // 6. Biga Esnaf İndirimleri Canlı Liste
  if (hasAnyKeyword(tokens, ['esnaf', 'indirim', 'kupon', 'firsat', 'berber', 'kafe', 'kirtasiye', 'lokanta'])) {
    const partners = db.prepare('SELECT name, category, discount_title FROM merchant_partners WHERE is_active = 1 ORDER BY total_redemptions DESC LIMIT 5').all();
    if (partners.length > 0) {
      const lines = partners.map((p) => `• ${p.name} (${p.category}): ${p.discount_title}`);
      return {
        intent: 'LIVE_MERCHANTS',
        confidence: 0.94,
        answer: `Biga anlaşmalı öğrenci indirimleri (${partners.length} aktif işletme):\n${lines.join('\n')}\n\nKuponunu 30 saniyelik dinamik QR veya 6 haneli kodla anında kullanabilirsin.`,
        actions: [{ route: 'merchants', label: 'İndirim Kuponu Al' }],
      };
    }
  }

  // 7. Aktif Yurt Turnuvaları
  if (hasAnyKeyword(tokens, ['turnuva', 'lig', 'satranc', 'fifa', 'masa tenisi', 'hali saha'])) {
    const tourns = db.prepare("SELECT title, sport_type, status, max_participants FROM dorm_tournaments WHERE status IN ('OPEN','ACTIVE') ORDER BY created_at DESC LIMIT 4").all();
    if (tourns.length > 0) {
      const lines = tourns.map((t) => `• ${t.title} (${t.sport_type}) — ${t.status === 'OPEN' ? 'Kayıt Açık' : 'Devam Ediyor'}`);
      return {
        intent: 'LIVE_TOURNAMENTS',
        confidence: 0.93,
        answer: `Aktif yurt turnuvaları:\n${lines.join('\n')}`,
        actions: [{ route: 'tournaments', label: 'Turnuva & Lig Tablosu' }],
      };
    }
  }

  return null;
}

function askBicanAi(db, { userId = null, query }) {
  ensureDefaultBicanFaqs(db);
  const rawQuery = String(query || '').trim().slice(0, 400);
  const norm = normalizeTr(rawQuery);
  const tokens = norm.split(' ').filter((t) => t.length >= 2);

  // 1) Canlı veritabanı niyeti kontrolü (Menü, Otobüs, Çamaşırhane, Arıza, Esnaf, Acil Durum, Turnuva)
  const liveMatch = queryLiveBicanIntent(db, userId, norm, tokens);
  if (liveMatch) {
    const logId = generateId('bai');
    db.prepare(`
      INSERT INTO bican_ai_logs (id, user_id, query_text, intent, matched_faq_id, response_text, confidence, created_at)
      VALUES (?, ?, ?, ?, NULL, ?, ?, ?)
    `).run(logId, userId, rawQuery, liveMatch.intent, liveMatch.answer, liveMatch.confidence, nowIso());
    return {
      logId,
      intent: liveMatch.intent,
      confidence: liveMatch.confidence,
      answer: liveMatch.answer,
      source: 'LIVE_DATA',
      actions: liveMatch.actions || [],
    };
  }

  // 2) İdare Yönetimli Bilgi Tabanı (FAQ) Bulanık Türkçe Eşleştirme
  const faqs = db.prepare('SELECT * FROM bican_ai_faq WHERE is_active = 1 ORDER BY priority DESC').all();
  let best = null;
  let bestScore = 0;

  for (const faq of faqs) {
    let kws = [];
    try { kws = JSON.parse(faq.keywords_json || '[]'); } catch (_) {}
    const qTokens = normalizeTr(faq.question).split(' ').filter((t) => t.length >= 3);
    const allKws = [...new Set([...kws.map(normalizeTr), ...qTokens])].filter(Boolean);

    let hits = 0;
    for (const qt of tokens) {
      let maxTokenScore = 0;
      for (const kw of allKws) {
        const s = tokenMatches(qt, kw);
        if (s > maxTokenScore) maxTokenScore = s;
      }
      hits += maxTokenScore;
    }

    const score = tokens.length > 0 ? Math.min(0.95, (hits / Math.max(1.5, Math.min(tokens.length, 4))) * 0.85 + (faq.priority || 5) * 0.01) : 0;
    if (score > bestScore) {
      bestScore = score;
      best = faq;
    }
  }

  const logId = generateId('bai');
  if (best && bestScore >= 0.35) {
    db.prepare('UPDATE bican_ai_faq SET hit_count = hit_count + 1 WHERE id = ?').run(best.id);
    db.prepare(`
      INSERT INTO bican_ai_logs (id, user_id, query_text, intent, matched_faq_id, response_text, confidence, created_at)
      VALUES (?, ?, ?, 'FAQ_MATCH', ?, ?, ?, ?)
    `).run(logId, userId, rawQuery, best.id, best.answer, Number(bestScore.toFixed(2)), nowIso());
    return {
      logId,
      intent: 'FAQ_MATCH',
      confidence: Number(bestScore.toFixed(2)),
      category: best.category,
      answer: best.answer,
      source: 'FAQ_KB',
      actions: best.action_route ? [{ route: best.action_route, label: best.action_label || 'Aç' }] : [],
    };
  }

  // 3) Cevapsız Soru Yakalama (İdare Bilgi Tabanına Ekleyebilsin)
  const fallback =
    'Bu sorunun kesin cevabını bilgi tabanımda bulamadım; sorunu Yurt İdaresinin "Bican AI Cevapsız Sorular" havuzuna kaydettim. İstersen doğrudan İdare Talep Kutusundan sorabilir veya aşağıdaki hızlı kısayolları kullanabilirsin.';
  db.prepare(`
    INSERT INTO bican_ai_logs (id, user_id, query_text, intent, matched_faq_id, response_text, confidence, created_at)
    VALUES (?, ?, ?, 'UNANSWERED', NULL, ?, 0.1, ?)
  `).run(logId, userId, rawQuery, fallback, nowIso());

  return {
    logId,
    intent: 'UNANSWERED',
    confidence: 0.1,
    answer: fallback,
    source: 'FALLBACK',
    actions: [
      { route: 'menu', label: 'Günün Menüsü' },
      { route: 'shuttle', label: 'Otobüs Saatleri' },
      { route: 'laundry', label: 'Çamaşırhane' },
      { route: 'tickets', label: 'Arıza Bildir' },
    ],
  };
}

module.exports = {
  ensureDefaultBicanFaqs,
  askBicanAi,
  normalizeTr,
};
