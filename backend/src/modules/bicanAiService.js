/**
 * KYKTagram v5.1.0 — KYK AI (Profil A · Tamamen Yerel · 0 TL · Eski Telefon Uyumlu)
 * 4 Katmanlı Doğal Türkçe NLU + SQLite FTS5 / Trigram RAG + Canlı SQLite Araçları + Sessiz Soru Havuzu
 */

const { generateId } = require('../utils/crypto');
const { getTurkeyDateKey, nowIso } = require('../utils/time');
const {
  normalizeTr,
  tokenizeAndNormalize,
  trigramDice,
  splitClauses,
  buildFtsQuery,
} = require('../services/turkishNlp');
const { KYK_KB_ENTRIES } = require('../data/kyk_kb_seed');

// Kısa süreli takip sorusu bağlam belleği (userId -> { lastTopic, lastCategory, updatedAt })
// Eski telefon RAM kısıtı için en fazla 500 kullanıcı, 10 dk TTL (< 0.5 MB)
const SESSION_CONTEXT = new Map();
const SESSION_TTL_MS = 10 * 60 * 1000;
const SESSION_MAX_ENTRIES = 500;

function getSessionContext(userId) {
  if (!userId) return null;
  const entry = SESSION_CONTEXT.get(userId);
  if (!entry) return null;
  if (Date.now() - entry.updatedAt > SESSION_TTL_MS) {
    SESSION_CONTEXT.delete(userId);
    return null;
  }
  return entry;
}

function setSessionContext(userId, category, keywords) {
  if (!userId) return;
  if (SESSION_CONTEXT.size >= SESSION_MAX_ENTRIES) {
    const firstKey = SESSION_CONTEXT.keys().next().value;
    if (firstKey) SESSION_CONTEXT.delete(firstKey);
  }
  SESSION_CONTEXT.set(userId, { category, keywords, updatedAt: Date.now() });
}

function ensureFtsTable(db) {
  try {
    db.exec(`
      CREATE VIRTUAL TABLE IF NOT EXISTS kyk_ai_fts USING fts5(
        faq_id UNINDEXED,
        category,
        question_norm,
        keywords_norm,
        answer_norm,
        tokenize = 'unicode61'
      );
    `);
    return true;
  } catch {
    return false;
  }
}

function syncKykAiFts(db) {
  if (!ensureFtsTable(db)) return false;
  try {
    const rows = db.prepare('SELECT id, category, question, keywords_json, answer FROM bican_ai_faq WHERE is_active = 1').all();
    const tx = db.transaction(() => {
      db.exec('DELETE FROM kyk_ai_fts');
      const ins = db.prepare('INSERT INTO kyk_ai_fts (faq_id, category, question_norm, keywords_norm, answer_norm) VALUES (?, ?, ?, ?, ?)');
      for (const r of rows) {
        let kws = [];
        try { kws = JSON.parse(r.keywords_json || '[]'); } catch { kws = []; }
        const qTok = tokenizeAndNormalize(r.question || '');
        const kTok = tokenizeAndNormalize(kws.join(' '));
        const aTok = tokenizeAndNormalize(r.answer || '');
        ins.run(
          r.id,
          normalizeTr(r.category || ''),
          `${qTok.normalized} ${qTok.stems.join(' ')}`,
          `${kTok.normalized} ${kTok.stems.join(' ')}`,
          aTok.normalized.slice(0, 400)
        );
      }
    });
    tx();
    return true;
  } catch {
    return false;
  }
}

function ensureDefaultKykFaqs(db) {
  const now = nowIso();
  const existing = db.prepare('SELECT question FROM bican_ai_faq').all();
  const existingSet = new Set(existing.map((r) => normalizeTr(r.question)));
  const ins = db.prepare(`
    INSERT INTO bican_ai_faq (id, category, question, keywords_json, answer, action_route, action_label, priority, is_active, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
  `);
  let inserted = 0;
  const tx = db.transaction(() => {
    for (const item of KYK_KB_ENTRIES) {
      if (existingSet.has(normalizeTr(item.question))) continue;
      ins.run(
        generateId('kfaq'),
        item.category,
        item.question,
        JSON.stringify(item.keywords || []),
        item.answer,
        item.actionRoute || null,
        item.actionLabel || null,
        item.priority || 8,
        now,
        now
      );
      inserted++;
    }
  });
  tx();
  syncKykAiFts(db);
  return inserted;
}

// ==================== KATMAN 2: CANLI SQLITE ARAÇLARI ====================
function queryLiveMenuTool(db, normQuery) {
  const asksMenu = /(bugun|yarin|aksam|sabah|kahvalti|oglen).*(yemek|menu|ne var|cikiyor)|(yemek|menu|kahvalti).*(ne var|nedir|neler|cikiyor|bugun|yarin)/.test(normQuery);
  if (!asksMenu) return null;
  const isTomorrow = normQuery.includes('yarin');
  const targetDate = isTomorrow
    ? new Date(Date.now() + 24 * 3600 * 1000 + 3 * 3600 * 1000).toISOString().slice(0, 10)
    : getTurkeyDateKey();
  try {
    const row = db.prepare('SELECT * FROM daily_menus WHERE menu_date = ?').get(targetDate);
    if (!row) {
      return {
        intent: 'LIVE_MENU',
        confidence: 0.92,
        source: 'LIVE_SQLITE',
        answer: `${isTomorrow ? 'Yarın' : 'Bugün'} (${targetDate}) için henüz yemekhane menüsü sisteme girilmemiş. Menü sekmesinden diğer günleri kontrol edebilirsin.`,
        actions: [{ route: 'menu', label: 'Menü Ekranını Aç' }],
      };
    }
    let bf = [];
    let dn = [];
    try { bf = JSON.parse(row.breakfast_json || '[]'); } catch {}
    try { dn = JSON.parse(row.dinner_json || '[]'); } catch {}
    const dayLabel = isTomorrow ? `Yarın (${targetDate})` : `Bugün (${targetDate})`;
    const parts = [`${dayLabel} Ahmet Bican Erkek KYK Menüsü:`];
    if (bf.length) parts.push(`• Kahvaltı (06:30–12:00): ${bf.join(', ')}`);
    if (dn.length) parts.push(`• Akşam Yemeği (16:00–22:30): ${dn.join(', ')}`);
    return {
      intent: 'LIVE_MENU',
      confidence: 0.96,
      source: 'LIVE_SQLITE',
      answer: parts.join('\n'),
      actions: [{ route: 'menu', label: 'Günün Menüsünü Gör' }],
    };
  } catch {
    return null;
  }
}

function queryLiveLaundryTool(db, userId, normQuery) {
  const isLaundryRuleQ = /(5 dk|5 dakika|gec kal|yanar mi|ceza|nasil|kural|deterjan|baskasi)/.test(normQuery);
  const asksMyLaundry = !isLaundryRuleQ && /(randevum|siram|kotam|yarin.*camasir|bugun.*camasir|bos makine|hangi makine|camasir.*var mi|kurutma.*var mi)/.test(normQuery);
  if (!asksMyLaundry) return null;
  try {
    const today = getTurkeyDateKey();
    const myActive = userId
      ? db.prepare(`
          SELECT b.booking_date, b.start_time, b.end_time, b.status, b.kind, b.checkin_code, m.label AS machine_label
          FROM laundry_bookings b
          JOIN laundry_machines m ON m.id = b.machine_id
          WHERE b.user_id = ? AND b.booking_date >= ?
            AND b.status IN ('BOOKED', 'WASHING', 'WASH_DONE', 'DRYING')
          ORDER BY b.booking_date ASC, b.start_time ASC
          LIMIT 3
        `).all(userId, today)
      : [];
    const totalActiveMachines = db.prepare("SELECT COUNT(*) AS c FROM laundry_machines WHERE is_out_of_order = 0").get();
    const outMachines = db.prepare("SELECT COUNT(*) AS c FROM laundry_machines WHERE is_out_of_order = 1").get();

    const lines = [];
    if (myActive.length > 0) {
      lines.push('Aktif çamaşırhane randevun bulundu:');
      for (const b of myActive) {
        lines.push(`• ${b.booking_date} ${b.start_time}–${b.end_time} | ${b.machine_label} (${b.status})${b.checkin_code ? ` · Onay Kodu: ${b.checkin_code}` : ''}`);
      }
    } else {
      lines.push('Şu an aktif bir çamaşırhane randevun görünmüyor.');
    }
    lines.push(`Çamaşırhanede şu an ${totalActiveMachines ? totalActiveMachines.c : 0} çalışır makine${outMachines && outMachines.c > 0 ? ` (${outMachines.c} bakımda)` : ''} bulunuyor.`);
    return {
      intent: 'LIVE_LAUNDRY',
      confidence: 0.95,
      source: 'LIVE_SQLITE',
      answer: lines.join('\n'),
      actions: [{ route: 'laundry', label: 'Çamaşırhane Ekranını Aç' }],
    };
  } catch {
    return null;
  }
}

function queryLiveShuttleTool(db, normQuery) {
  const asksShuttle = /(otobus|ring|servis|dolmus).*(kacta|ne zaman|siradaki|sonraki|saat|var mi|bugun)/.test(normQuery);
  if (!asksShuttle) return null;
  try {
    const trNow = new Date(Date.now() + 3 * 3600 * 1000);
    const curHHMM = trNow.toISOString().slice(11, 16);
    const dow = trNow.getUTCDay(); // 0=Paz, 6=Cmt
    const dayKey = dow === 0 ? 'sunday' : (dow === 6 ? 'saturday' : 'weekday');
    const routes = db.prepare(`
      SELECT route_name, direction, departure_times_json, schedule_json
      FROM shuttle_routes
      WHERE is_active = 1
      ORDER BY sort_order ASC, route_name ASC
    `).all();
    const upcoming = [];
    for (const r of routes) {
      let times = [];
      try {
        const sched = r.schedule_json ? JSON.parse(r.schedule_json) : null;
        if (sched && Array.isArray(sched[dayKey]) && sched[dayKey].length) {
          times = sched[dayKey];
        } else {
          const parsed = JSON.parse(r.departure_times_json || '[]');
          if (Array.isArray(parsed)) times = parsed;
        }
      } catch {}
      for (const rawT of times) {
        const t = String(rawT || '').trim();
        if (/^\d{2}:\d{2}$/.test(t) && t >= curHHMM) {
          upcoming.push({ departure_time: t, route_name: r.route_name, direction: r.direction });
        }
      }
    }
    upcoming.sort((a, b) => a.departure_time.localeCompare(b.departure_time));
    const top = upcoming.slice(0, 4);
    if (top.length > 0) {
      const list = top.map((r) => `• ${r.departure_time} — ${r.route_name}${r.direction ? ` (${r.direction})` : ''}`).join('\n');
      return {
        intent: 'LIVE_SHUTTLE',
        confidence: 0.95,
        source: 'LIVE_SQLITE',
        answer: `Şu anki saate (${curHHMM}) göre sıradaki yurt önü seferleri:\n${list}`,
        actions: [
          { route: 'shuttle_alarm', label: `${top[0].departure_time}'e Alarm Kur`, payload: top[0].departure_time },
          { route: 'shuttle', label: 'Tüm Otobüs Saatleri' },
        ],
      };
    }
  } catch {}
  return null;
}

function queryLiveTicketsTool(db, userId, normQuery) {
  const asksMyTickets = /(ariza.*durum|arizalarim|kaydim.*ne oldu|taleplerim|teknik.*durum)/.test(normQuery);
  if (!asksMyTickets || !userId) return null;
  try {
    const rows = db.prepare(`
      SELECT title, category, status, created_at
      FROM maintenance_tickets
      WHERE user_id = ?
      ORDER BY created_at DESC
      LIMIT 3
    `).all(userId);
    if (!rows.length) {
      return {
        intent: 'LIVE_TICKETS',
        confidence: 0.93,
        source: 'LIVE_SQLITE',
        answer: 'Açık veya geçmiş bir teknik arıza kaydın bulunmuyor. Odanda bir sorun varsa hemen yeni kayıt açabilirsin.',
        actions: [{ route: 'tickets', label: 'Arıza Bildir' }],
      };
    }
    const list = rows.map((r) => `• ${r.category}: ${r.title} → Durum: ${r.status}`).join('\n');
    return {
      intent: 'LIVE_TICKETS',
      confidence: 0.95,
      source: 'LIVE_SQLITE',
      answer: `Son teknik arıza kayıtlarının güncel durumu:\n${list}`,
      actions: [{ route: 'tickets', label: 'Arıza Kayıtlarım' }],
    };
  } catch {
    return null;
  }
}

function queryLiveAnnouncementsTool(db, normQuery) {
  const asksAnn = /(son duyuru|duyurular|yeni duyuru|idare.*duyuru)/.test(normQuery);
  if (!asksAnn) return null;
  try {
    const now = nowIso();
    const rows = db.prepare(`
      SELECT title, body, created_at
      FROM dorm_announcements
      WHERE is_active = 1 AND (expires_at IS NULL OR expires_at = '' OR expires_at > ?)
      ORDER BY is_pinned DESC, created_at DESC
      LIMIT 3
    `).all(now);
    if (rows && rows.length) {
      const list = rows.map((r) => `• ${r.title}: ${String(r.body || '').slice(0, 110)}`).join('\n');
      return {
        intent: 'LIVE_ANNOUNCEMENTS',
        confidence: 0.94,
        source: 'LIVE_SQLITE',
        answer: `Yurt İdaresinin son duyuruları:\n${list}`,
        actions: [{ route: 'announcements', label: 'Tüm Duyurular' }],
      };
    }
  } catch {}
  return null;
}

// ==================== KATMAN 3: HİBRİT YEREL RAG (FTS5 + TRIGRAM + STEM) ====================
function searchLocalKb(db, clauseText, sessionCtx) {
  const { normalized, tokens, stems } = tokenizeAndNormalize(clauseText);
  if (!tokens.length && !stems.length) return null;

  // Kısa takip sorusuysa ("peki ya hafta sonu?") önceki oturum kategorisini ipucu olarak ekle
  const isFollowUp = tokens.length <= 3 && sessionCtx && /^(peki|ya|hafta|cumartesi|pazar|ucret|saat|iptal|nasil|kac)/.test(normalized);
  const augmentedTokens = isFollowUp ? [...new Set([...tokens, ...(sessionCtx.keywords || []).slice(0, 3)])] : tokens;
  const augmentedStems = isFollowUp ? [...new Set([...stems, ...(sessionCtx.keywords || []).slice(0, 3)])] : stems;

  // 1) SQLite FTS5 aday ön seçimi (çok hızlı < 3 ms)
  const ftsScores = new Map();
  try {
    const ftsQuery = buildFtsQuery(augmentedTokens, augmentedStems);
    if (ftsQuery) {
      const ftsRows = db.prepare(`
        SELECT faq_id, bm25(kyk_ai_fts, 0.0, 1.0, 3.0, 4.0, 1.2) AS rank
        FROM kyk_ai_fts
        WHERE kyk_ai_fts MATCH ?
        ORDER BY rank ASC
        LIMIT 15
      `).all(ftsQuery);
      for (const r of ftsRows) {
        // bm25 negatif/küçük değer = daha iyi eşleşme
        const score = 1 / (1 + Math.exp(r.rank * 0.25));
        ftsScores.set(r.faq_id, score);
      }
    }
  } catch {}

  const faqs = db.prepare('SELECT * FROM bican_ai_faq WHERE is_active = 1').all();
  let best = null;
  let bestScore = 0;

  for (const faq of faqs) {
    let kws = [];
    try { kws = JSON.parse(faq.keywords_json || '[]'); } catch { kws = []; }
    const qInfo = tokenizeAndNormalize(faq.question || '');
    const kwInfo = tokenizeAndNormalize(kws.join(' '));
    const catNorm = normalizeTr(faq.category || '');

    const faqStemSet = new Set([...qInfo.stems, ...kwInfo.stems]);
    const faqTokenSet = new Set([...qInfo.tokens, ...kwInfo.tokens]);

    // A) Stem + Token örtüşme oranı
    let matchedCount = 0;
    for (let i = 0; i < augmentedTokens.length; i++) {
      const t = augmentedTokens[i];
      const s = augmentedStems[i] || t;
      if (faqTokenSet.has(t) || faqStemSet.has(s)) {
        matchedCount += 1.0;
      } else {
        // Yazım hatası için 3-gram yakınlık kontrolü
        let bestFuzzy = 0;
        for (const ft of faqTokenSet) {
          if (Math.abs(ft.length - t.length) > 3) continue;
          const d = trigramDice(t, ft);
          if (d > bestFuzzy) bestFuzzy = d;
        }
        if (bestFuzzy >= 0.62) matchedCount += bestFuzzy * 0.85;
      }
    }
    if (matchedCount < 0.85) continue;
    const recallScore = augmentedTokens.length > 0 ? matchedCount / augmentedTokens.length : 0;

    // B) Soru metni trigram benzerliği
    const triScore = trigramDice(normalized, qInfo.normalized);

    // C) FTS5 BM25 skoru
    const ftsScore = ftsScores.get(faq.id) || 0;

    // D) Oturum bağlamı + öncelik katkısı
    const ctxBoost = isFollowUp && sessionCtx && normalizeTr(sessionCtx.category) === catNorm ? 0.12 : 0;
    const prioBoost = Math.min(0.05, ((faq.priority || 5) / 10) * 0.05);

    const finalScore = Math.min(
      0.99,
      recallScore * 0.52 + ftsScore * 0.25 + triScore * 0.18 + ctxBoost + prioBoost
    );

    if (finalScore > bestScore) {
      bestScore = finalScore;
      best = { faq, score: finalScore, tokens: kwInfo.tokens };
    }
  }

  return best && best.score >= 0.45 ? best : null;
}

function queryLiveCargoTool(db, userId, normQuery) {
  if (!/(kargo|paket|danisma.*gel|kargom)/.test(normQuery) || !userId) return null;
  try {
    const u = db.prepare('SELECT block_room FROM users WHERE id = ?').get(userId);
    const roomNorm = String(u?.block_room || '').trim().toUpperCase();
    const rows = db.prepare(`
      SELECT carrier, note, status, created_at
      FROM cargo_notifications
      WHERE status = 'WAITING' AND (recipient_user_id = ? OR (? != '' AND UPPER(room_no) = ?))
      ORDER BY created_at DESC LIMIT 5
    `).all(userId, roomNorm, roomNorm);
    if (rows.length > 0) {
      const list = rows.map((r) => `• ${r.carrier || 'Kargo'}${r.note ? ` — ${r.note}` : ''}`).join('\n');
      return {
        intent: 'LIVE_CARGO',
        confidence: 0.96,
        source: 'LIVE_SQLITE',
        answer: `Danışmada bekleyen ${rows.length} kargon bulunuyor:\n${list}\nKimliğinle danışmadan teslim alabilirsin.`,
        actions: [{ route: 'cargo', label: 'Kargolarımı Gör' }],
      };
    }
    return {
      intent: 'LIVE_CARGO',
      confidence: 0.92,
      source: 'LIVE_SQLITE',
      answer: 'Şu an danışmada senin veya odan adına bekleyen bir kargo kaydı görünmüyor. Kargon ulaştığında sana anında bildirim düşecek.',
      actions: [{ route: 'cargo', label: 'Kargo Geçmişi' }],
    };
  } catch {
    return null;
  }
}

function answerSingleClause(db, userId, clause, sessionCtx) {
  const { normalized } = tokenizeAndNormalize(clause);

  // Önce canlı SQLite araçlarını kontrol et (en güncel, sıfır halüsinasyon)
  const liveHit =
    queryLiveMenuTool(db, normalized) ||
    queryLiveLaundryTool(db, userId, normalized) ||
    queryLiveShuttleTool(db, normalized) ||
    queryLiveCargoTool(db, userId, normalized) ||
    queryLiveTicketsTool(db, userId, normalized) ||
    queryLiveAnnouncementsTool(db, normalized);

  if (liveHit) return liveHit;

  // Sonra yerel FTS5 + Trigram + Stem bilgi tabanında ara
  const kbHit = searchLocalKb(db, clause, sessionCtx);
  if (kbHit) {
    setSessionContext(userId, kbHit.faq.category, kbHit.tokens);
    const acts = kbHit.faq.action_route
      ? [{ route: kbHit.faq.action_route, label: kbHit.faq.action_label || 'İlgili Ekranı Aç' }]
      : [];
    if (/(son giris|23:00|gec kal)/.test(normalized) && !acts.some((a) => a.route === 'curfew_reminder')) {
      acts.push({ route: 'curfew_reminder', label: '22:15 Son Giriş Hatırlatıcısı' });
    }
    return {
      intent: 'FAQ_MATCH',
      faqId: kbHit.faq.id,
      category: kbHit.faq.category,
      confidence: Number(kbHit.score.toFixed(3)),
      source: 'LOCAL_KB_FTS5',
      answer: kbHit.faq.answer,
      actions: acts,
    };
  }
  return null;
}

async function askKykAi(db, { userId = null, query = '' }) {
  const faqCount = db.prepare('SELECT COUNT(*) AS c FROM bican_ai_faq').get();
  if (!faqCount || faqCount.c === 0) {
    ensureDefaultKykFaqs(db);
  }
  const rawQuery = String(query || '').trim();
  const logId = generateId('ailog');
  const now = nowIso();

  if (!rawQuery || rawQuery.length < 2) {
    return {
      logId,
      intent: 'GREETING',
      confidence: 1.0,
      source: 'LOCAL_GREETING',
      answer: 'Merhaba! Ben KYK AI. Ahmet Bican Erkek KYK yemekhane menüsü, otobüs saatleri, çamaşırhane randevun, yurt kuralları, izin, burs veya arıza kaydı gibi her konuda yardımcı olabilirim. Ne sormak istersin?',
      actions: [
        { route: 'menu', label: 'Günün Menüsü' },
        { route: 'laundry', label: 'Çamaşırhane' },
        { route: 'shuttle', label: 'Otobüs Saatleri' },
        { route: 'tickets', label: 'Arıza Bildir' },
      ],
    };
  }

  const normFull = normalizeTr(rawQuery);
  if (/^(merhaba|selam|slm|sa|selamun aleykum|gunaydin|iyi aksamlar|iyi geceler|nasilsin|tesekkur|sagol|eyvallah)$/.test(normFull)) {
    const isThanks = /(tesekkur|sagol|eyvallah)/.test(normFull);
    return {
      logId,
      intent: 'GREETING',
      confidence: 1.0,
      source: 'LOCAL_GREETING',
      answer: isThanks
        ? 'Rica ederim! Yurtla ilgili başka bir sorun olursa istediğin zaman yazabilirsin.'
        : 'Selam! Ahmet Bican Erkek KYK ile ilgili yemek, çamaşırhane, otobüs saatleri, izin, Wi-Fi veya kurallar hakkında ne sormak istersin?',
      actions: [
        { route: 'menu', label: 'Günün Menüsü' },
        { route: 'laundry', label: 'Çamaşırhane' },
        { route: 'shuttle', label: 'Otobüs Saatleri' },
      ],
    };
  }

  const sessionCtx = getSessionContext(userId);
  const clauses = splitClauses(rawQuery);
  const answers = [];
  const actionsMap = new Map();
  let topConfidence = 0;
  let primaryFaqId = null;
  let primaryIntent = 'FAQ_MATCH';
  let primarySource = 'LOCAL_KB_FTS5';

  for (const clause of clauses) {
    const res = answerSingleClause(db, userId, clause, sessionCtx);
    if (res) {
      if (!answers.includes(res.answer)) answers.push(res.answer);
      if (res.confidence > topConfidence) {
        topConfidence = res.confidence;
        primaryFaqId = res.faqId || null;
        primaryIntent = res.intent;
        primarySource = res.source;
      }
      for (const act of res.actions || []) {
        if (act && act.route && !actionsMap.has(act.route)) {
          actionsMap.set(act.route, act);
        }
      }
    }
  }

  if (answers.length > 0) {
    const combinedAnswer = answers.join('\n\n');
    try {
      db.prepare(`
        INSERT INTO bican_ai_logs (id, user_id, query_text, intent, matched_faq_id, response_text, confidence, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      `).run(logId, userId, rawQuery, primaryIntent, primaryFaqId, combinedAnswer, topConfidence, now);
    } catch {}
    return {
      logId,
      intent: primaryIntent,
      confidence: topConfidence,
      answer: combinedAnswer,
      source: primarySource,
      actions: Array.from(actionsMap.values()).slice(0, 4),
    };
  }

  // Katman 4: Halüsinasyon Önleme & Sessiz Soru Havuzu (kullanıcıya havuzdan bahsetmeden)
  const fallback =
    'Bu konuda şu an elimde doğrulanmış net bir bilgi bulunmuyor. Yemekhane menüsü, otobüs saatleri, çamaşırhane randevusu, yurt izin/giriş kuralları, GSB Wi-Fi, burs/ücret veya teknik arıza konularında hemen yardımcı olabilirim; dilersen aşağıdaki ekranlara da göz atabilirsin.';
  try {
    db.prepare(`
      INSERT INTO bican_ai_logs (id, user_id, query_text, intent, matched_faq_id, response_text, confidence, created_at)
      VALUES (?, ?, ?, 'UNANSWERED', NULL, ?, 0.12, ?)
    `).run(logId, userId, rawQuery, fallback, now);
  } catch {}

  return {
    logId,
    intent: 'UNANSWERED',
    confidence: 0.12,
    answer: fallback,
    source: 'FALLBACK',
    actions: [
      { route: 'menu', label: 'Günün Menüsü' },
      { route: 'shuttle', label: 'Otobüs Saatleri' },
      { route: 'laundry', label: 'Çamaşırhane' },
      { route: 'crowd', label: 'Canlı Yoğunluk' },
      { route: 'tickets', label: 'Arıza Bildir' },
    ],
  };
}

module.exports = {
  ensureDefaultKykFaqs,
  syncKykAiFts,
  askKykAi,
  // Geriye dönük uyumluluk
  ensureDefaultBicanFaqs: ensureDefaultKykFaqs,
  askBicanAi: askKykAi,
  normalizeTr,
};
