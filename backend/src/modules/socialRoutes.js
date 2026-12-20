const { getDb } = require('../db/database');
const { generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey, addHoursIso } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { checkAntiSpam } = require('../moderation/antiSpam');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { emitToUser, emitToAdmins, emitToAll } = require('../services/realtime');
const { verifyRequestUser } = require('./authPlugin');

function enqueueModeration(db, { entityType, entityId, authorId, reasons, riskScore, snapshot }) {
  const qId = generateId('mod');
  db.prepare(`
    INSERT INTO moderation_queue (id, entity_type, entity_id, author_id, reason, risk_score, snapshot_json, status, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, 'PENDING', ?)
  `).run(qId, entityType, entityId, authorId, reasons.join(', ') || 'RISK_THRESHOLD', riskScore, JSON.stringify(snapshot), nowIso());
  emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED', entityType, entityId });
  return qId;
}


function buildPostPoll(db, postRow, uid) {
  if (!postRow || !postRow.poll_options_json) return null;
  let opts = [];
  try {
    const parsed = JSON.parse(postRow.poll_options_json);
    if (Array.isArray(parsed)) opts = parsed.map((x) => String(x || '').trim()).filter(Boolean);
  } catch {
    return null;
  }
  if (opts.length < 2) return null;
  const votes = db.prepare('SELECT option_index, COUNT(*) AS c FROM post_poll_votes WHERE post_id = ? GROUP BY option_index').all(postRow.id);
  const countMap = {};
  let totalVotes = 0;
  for (const v of votes) {
    countMap[v.option_index] = Number(v.c);
    totalVotes += Number(v.c);
  }
  const myRow = db.prepare('SELECT option_index FROM post_poll_votes WHERE post_id = ? AND user_id = ?').get(postRow.id, uid);
  return {
    options: opts.map((text, index) => ({ index, text, votes: countMap[index] || 0 })),
    totalVotes,
    myVote: myRow ? Number(myRow.option_index) : null,
  };
}

function isBlockedBetween(db, userA, userB) {
  const row = db
    .prepare('SELECT 1 FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1')
    .get(userA, userB, userB, userA);
  return Boolean(row);
}

async function socialRoutes(fastify) {
  // === POST AKIŞI ===
  fastify.get('/api/v1/posts', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const limit = Math.min(50, Number(request.query.limit || 20));
    const offset = Math.max(0, Number(request.query.offset || 0));
    const before = request.query.before ? String(request.query.before).trim() : null;
    const uid = request.user.id;

    const rows = before
      ? db.prepare(`
          SELECT p.*, u.username, u.display_name, u.avatar_url, u.custom_badge, u.dorm_name, u.block_room,
            EXISTS(SELECT 1 FROM post_likes pl WHERE pl.post_id = p.id AND pl.user_id = ?) AS liked_by_me,
            EXISTS(SELECT 1 FROM post_saves ps WHERE ps.post_id = p.id AND ps.user_id = ?) AS saved_by_me,
            EXISTS(SELECT 1 FROM user_follows uf WHERE uf.follower_id = ? AND uf.following_id = p.user_id) AS following_by_me
          FROM posts p
          JOIN users u ON u.id = p.user_id
          WHERE p.moderation_status IN ('PUBLISHED', 'APPROVED')
            AND u.status = 'ACTIVE'
            AND p.created_at < ?
            AND p.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
            AND p.user_id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)
            AND p.user_id NOT IN (SELECT muted_id FROM user_mutes WHERE muter_id = ?)
          ORDER BY p.created_at DESC
          LIMIT ?
        `).all(uid, uid, uid, before, uid, uid, uid, limit)
      : db.prepare(`
          SELECT p.*, u.username, u.display_name, u.avatar_url, u.custom_badge, u.dorm_name, u.block_room,
            EXISTS(SELECT 1 FROM post_likes pl WHERE pl.post_id = p.id AND pl.user_id = ?) AS liked_by_me,
            EXISTS(SELECT 1 FROM post_saves ps WHERE ps.post_id = p.id AND ps.user_id = ?) AS saved_by_me,
            EXISTS(SELECT 1 FROM user_follows uf WHERE uf.follower_id = ? AND uf.following_id = p.user_id) AS following_by_me
          FROM posts p
          JOIN users u ON u.id = p.user_id
          WHERE p.moderation_status IN ('PUBLISHED', 'APPROVED')
            AND u.status = 'ACTIVE'
            AND p.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
            AND p.user_id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)
            AND p.user_id NOT IN (SELECT muted_id FROM user_mutes WHERE muter_id = ?)
          ORDER BY p.created_at DESC
          LIMIT ? OFFSET ?
        `).all(uid, uid, uid, uid, uid, uid, limit, offset);

    const mediaStmt = db.prepare('SELECT id, url, thumb_url, sort_order FROM post_media WHERE post_id = ? ORDER BY sort_order ASC');
    const items = rows.map((r) => ({
      ...r,
      liked_by_me: Boolean(r.liked_by_me),
      saved_by_me: Boolean(r.saved_by_me),
      following_by_me: Boolean(r.following_by_me),
      media: mediaStmt.all(r.id),
      poll: buildPostPoll(db, r, uid),
    }));

    const nextCursor = items.length > 0 ? items[items.length - 1].created_at : null;
    return reply.send({ items, nextCursor });
  });

  // === POST OLUŞTURMA (GÜNLÜK 1 POST SINIRI + MAX 3 FOTO + ANTI-SPAM + MODERASYON) ===
  fastify.post('/api/v1/posts', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const todayTr = getTurkeyDateKey();

    const alreadyActive = db.prepare(`
      SELECT id FROM posts
      WHERE user_id = ? AND post_date_tr = ?
        AND moderation_status NOT IN ('REJECTED', 'DELETED_BY_USER')
      LIMIT 1
    `).get(uid, todayTr);
    const alreadyUsed = db.prepare(`
      SELECT id FROM daily_post_usage
      WHERE user_id = ? AND date_key = ? AND refunded = 0
      LIMIT 1
    `).get(uid, todayTr);
    const already = alreadyActive || alreadyUsed;

    if (already) {
      return reply.code(429).send({
        error: 'Günde en fazla 1 post paylaşabilirsiniz (Türkiye saati 00:00 itibarıyla yenilenir).',
        code: 'DAILY_POST_LIMIT_REACHED',
      });
    }

    let caption = '';
    let rawPollOptions = null;
    const imageBuffers = [];

    if (request.isMultipart()) {
      const parts = request.parts();
      for await (const part of parts) {
        if (part.type === 'file') {
          if (imageBuffers.length >= 3) {
            return reply.code(400).send({ error: 'Bir postta en fazla 3 fotoğraf paylaşabilirsiniz.' });
          }
          imageBuffers.push(await part.toBuffer());
        } else if (part.fieldname === 'caption') {
          caption = String(part.value || '');
        } else if (part.fieldname === 'pollOptions') {
          rawPollOptions = part.value;
        }
      }
    } else {
      caption = String((request.body && request.body.caption) || '');
      rawPollOptions = request.body && request.body.pollOptions;
    }

    let pollOptions = [];
    if (rawPollOptions) {
      try {
        const parsed = typeof rawPollOptions === 'string' ? JSON.parse(rawPollOptions) : rawPollOptions;
        if (Array.isArray(parsed)) {
          pollOptions = parsed.map((x) => String(x || '').trim().slice(0, 60)).filter(Boolean).slice(0, 4);
        }
      } catch {}
    }
    const pollOptionsJson = pollOptions.length >= 2 ? JSON.stringify(pollOptions) : '';

    if (!caption.trim() && imageBuffers.length === 0) {
      return reply.code(400).send({ error: 'Post için en az bir metin veya fotoğraf gereklidir.' });
    }

    const spam = await checkAntiSpam(db, { userId: uid, ip: request.ip, actionType: 'POST', contentText: caption });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const textMod = moderateText({ text: `${caption} ${pollOptions.join(' ')}`.trim(), userId: uid, allowHashtags: true });
    let combinedRisk = textMod.riskScore;
    const combinedReasons = [...textMod.reasons];
    const savedMedia = [];

    try {
      for (const buf of imageBuffers) {
        const processed = await processAndSaveImage({ buffer: buf, category: 'posts', db });
        savedMedia.push(processed);
        if (processed.nsfwResult.action === 'QUARANTINE') {
          combinedRisk = Math.max(combinedRisk, processed.nsfwResult.riskScore);
          combinedReasons.push(...processed.nsfwResult.reasons);
        }
      }
    } catch (err) {
      for (const m of savedMedia) {
        safeUnlink(m.filePath);
        safeUnlink(m.thumbPath);
      }
      return reply.code(err.statusCode || 400).send({ error: err.message });
    }

    const status = combinedRisk >= 0.6 ? 'PENDING_MODERATION' : 'PUBLISHED';
    const postId = generateId('pst');
    const now = nowIso();

    db.prepare(`
      INSERT INTO posts (id, user_id, caption, hashtags, post_date_tr, moderation_status, risk_score, risk_reasons_json, poll_options_json, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(postId, uid, caption.trim(), textMod.hashtags.join(' '), todayTr, status, combinedRisk, JSON.stringify(combinedReasons), pollOptionsJson, now, now);

    const insMedia = db.prepare(`
      INSERT INTO post_media (id, post_id, file_path, thumb_path, url, thumb_url, size_bytes, sort_order, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    savedMedia.forEach((m, idx) => {
      insMedia.run(m.id, postId, m.filePath, m.thumbPath, m.url, m.thumbUrl, m.sizeBytes, idx, now);
    });

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'POST',
        entityId: postId,
        authorId: uid,
        reasons: combinedReasons,
        riskScore: combinedRisk,
        snapshot: { caption: caption.trim(), mediaUrls: savedMedia.map((m) => m.url) },
      });
      await notifyAdmins(db, {
        title: 'Yeni Karantina Postu',
        body: `@${request.user.username} gönderisi filtreye takıldı (${combinedReasons.join(', ')}).`,
        entityType: 'POST',
        entityId: postId,
      });
    } else {
      try {
      db.prepare('INSERT INTO daily_post_usage (id, user_id, post_id, date_key, created_at, refunded) VALUES (?, ?, ?, ?, ?, 0)')
        .run(generateId('dpu'), uid, postId, todayTr, now);
    } catch (_) {}
    emitToAll({ type: 'FEED_UPDATED', postId, action: 'CREATED' });
    }

    return reply.code(201).send({
      id: postId,
      moderationStatus: status,
      quarantined: status === 'PENDING_MODERATION',
      reasons: status === 'PENDING_MODERATION' ? combinedReasons : [],
      media: savedMedia.map((m) => ({ id: m.id, url: m.url, thumb_url: m.thumbUrl })),
    });
  });

  // === KENDİ POSTUNU SİL ===
  // P1.1: Tekil Post Detay Endpoint'i (Profildeki posta tıklayınca açılır)
  fastify.get('/api/v1/posts/:postId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const p = db.prepare(`
      SELECT p.*, u.username, u.display_name, u.avatar_url, u.custom_badge, u.dorm_name, u.block_room,
        EXISTS(SELECT 1 FROM post_likes pl WHERE pl.post_id = p.id AND pl.user_id = ?) AS liked_by_me,
        EXISTS(SELECT 1 FROM post_saves ps WHERE ps.post_id = p.id AND ps.user_id = ?) AS saved_by_me
      FROM posts p
      JOIN users u ON u.id = p.user_id
      WHERE p.id = ? AND (p.moderation_status IN ('PUBLISHED', 'APPROVED') OR p.user_id = ? OR ? != 'STUDENT')
    `).get(uid, uid, request.params.postId, uid, request.user.role);
    if (!p) return reply.code(404).send({ error: 'Gönderi bulunamadı.' });

    const media = db.prepare('SELECT id, url, thumb_url, sort_order FROM post_media WHERE post_id = ? ORDER BY sort_order ASC').all(p.id);
    const comments = db.prepare(`
      SELECT c.*, u.username, u.display_name, u.avatar_url, u.custom_badge
      FROM post_comments c
      JOIN users u ON u.id = c.user_id
      WHERE c.post_id = ? AND c.moderation_status IN ('PUBLISHED', 'APPROVED')
      ORDER BY c.created_at ASC
      LIMIT 100
    `).all(p.id);

    return reply.send({
      post: {
        ...p,
        liked_by_me: Boolean(p.liked_by_me),
        saved_by_me: Boolean(p.saved_by_me),
        media,
        poll: buildPostPoll(db, p, uid),
      },
      comments,
    });
  });

  fastify.delete('/api/v1/posts/:postId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const post = db.prepare('SELECT id, user_id, created_at FROM posts WHERE id = ?').get(request.params.postId);
    if (!post) return reply.code(404).send({ error: 'Post bulunamadı.' });
    if (post.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu gönderiyi silme yetkiniz yok.' });
    }
    const medias = db.prepare('SELECT file_path, thumb_path FROM post_media WHERE post_id = ?').all(post.id);
    for (const m of medias) {
      safeUnlink(m.file_path);
      safeUnlink(m.thumb_path);
    }
    const createdMs = Date.parse(post.created_at || '');
    const within5Min = !Number.isNaN(createdMs) && (Date.now() - createdMs <= 5 * 60 * 1000);
    if (within5Min || request.user.role !== 'STUDENT') {
      db.prepare('UPDATE daily_post_usage SET refunded = 1 WHERE post_id = ?').run(post.id);
    }
    db.prepare("UPDATE posts SET moderation_status = 'DELETED_BY_USER', updated_at = ? WHERE id = ?").run(nowIso(), post.id);
    emitToAll({ type: 'FEED_UPDATED', postId: post.id, action: 'DELETED' });
    return reply.send({
      ok: true,
      quotaRefunded: within5Min || request.user.role !== 'STUDENT',
      message: within5Min
        ? 'Gönderi silindi (ilk 5 dakika içinde silindiği için günlük hakkınız iade edildi).'
        : 'Gönderi silindi (5 dakika geçtiği için günlük paylaşım hakkı yarın 00:00’da yenilenir).',
    });
  });


  // V2.3: Post Anketine Oy Verme
  fastify.post('/api/v1/posts/:postId/poll/vote', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const post = db.prepare('SELECT id, poll_options_json FROM posts WHERE id = ?').get(request.params.postId);
    if (!post || !post.poll_options_json) {
      return reply.code(404).send({ error: 'Bu gönderide anket bulunmuyor.' });
    }
    let opts = [];
    try { opts = JSON.parse(post.poll_options_json); } catch {}
    const optionIndex = Number((request.body && request.body.optionIndex) ?? -1);
    if (!Number.isInteger(optionIndex) || optionIndex < 0 || optionIndex >= opts.length) {
      return reply.code(400).send({ error: 'Geçersiz anket seçeneği.' });
    }
    db.prepare('INSERT OR REPLACE INTO post_poll_votes (post_id, user_id, option_index, created_at) VALUES (?, ?, ?, ?)')
      .run(post.id, uid, optionIndex, nowIso());
    emitToAll({ type: 'FEED_UPDATED', postId: post.id, action: 'POLL_VOTED' });
    return reply.send({ ok: true, poll: buildPostPoll(db, post, uid) });
  });

  // === BEĞENİ ===
  fastify.post('/api/v1/posts/:postId/like', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { postId } = request.params;
    const uid = request.user.id;
    const post = db.prepare('SELECT id, user_id FROM posts WHERE id = ?').get(postId);
    if (!post) return reply.code(404).send({ error: 'Post bulunamadı.' });

    const existing = db.prepare('SELECT 1 FROM post_likes WHERE post_id = ? AND user_id = ?').get(postId, uid);
    if (existing) {
      db.prepare('DELETE FROM post_likes WHERE post_id = ? AND user_id = ?').run(postId, uid);
      db.prepare('UPDATE posts SET likes_count = MAX(0, likes_count - 1) WHERE id = ?').run(postId);
      const count = db.prepare('SELECT likes_count FROM posts WHERE id = ?').get(postId).likes_count;
      return reply.send({ liked: false, likesCount: count });
    }

    db.prepare('INSERT INTO post_likes (post_id, user_id, created_at) VALUES (?, ?, ?)').run(postId, uid, nowIso());
    db.prepare('UPDATE posts SET likes_count = likes_count + 1 WHERE id = ?').run(postId);
    const count = db.prepare('SELECT likes_count FROM posts WHERE id = ?').get(postId).likes_count;

    if (post.user_id !== uid) {
      await notifyUser(db, {
        userId: post.user_id,
        actorId: uid,
        type: 'LIKE',
        groupKey: `like:${postId}`,
        title: 'Yeni Beğeni',
        body: `@${request.user.username} gönderini beğendi.`,
        entityType: 'POST',
        entityId: postId,
      });
    }
    return reply.send({ liked: true, likesCount: count });
  });

  // === KAYDET (POST) ===
  fastify.post('/api/v1/posts/:postId/save', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { postId } = request.params;
    const uid = request.user.id;
    const postExists = db.prepare('SELECT id FROM posts WHERE id = ?').get(postId);
    if (!postExists) return reply.code(404).send({ error: 'Gönderi bulunamadı.' });
    const existing = db.prepare('SELECT 1 FROM post_saves WHERE user_id = ? AND post_id = ?').get(uid, postId);
    if (existing) {
      db.prepare('DELETE FROM post_saves WHERE user_id = ? AND post_id = ?').run(uid, postId);
      return reply.send({ saved: false });
    }
    db.prepare('INSERT INTO post_saves (user_id, post_id, created_at) VALUES (?, ?, ?)').run(uid, postId, nowIso());
    return reply.send({ saved: true });
  });

  // === YORUMLAR ===
  fastify.get('/api/v1/posts/:postId/comments', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const items = db.prepare(`
      SELECT c.*, u.username, u.display_name, u.avatar_url, u.custom_badge
      FROM post_comments c
      JOIN users u ON u.id = c.user_id
      WHERE c.post_id = ?
        AND c.moderation_status IN ('PUBLISHED', 'APPROVED')
        AND c.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
        AND c.user_id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)
      ORDER BY c.created_at ASC
    `).all(request.params.postId, uid, uid);
    return reply.send({ items });
  });

  fastify.post('/api/v1/posts/:postId/comments', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { postId } = request.params;
    const body = String((request.body && request.body.body) || '').trim();
    if (!body) return reply.code(400).send({ error: 'Yorum boş olamaz.' });

    const slowOn = db.prepare("SELECT value FROM server_settings WHERE key = 'slow_mode_enabled'").get()?.value === 'true';
    if (slowOn && !['SUPER_ADMIN', 'MODERATOR'].includes(request.user.role)) {
      const cd = Number(db.prepare("SELECT value FROM server_settings WHERE key = 'slow_mode_cooldown_sec'").get()?.value || 30);
      const lastCmt = db.prepare('SELECT created_at FROM post_comments WHERE user_id = ? ORDER BY created_at DESC LIMIT 1').get(request.user.id);
      if (lastCmt && lastCmt.created_at) {
        const diffSec = Math.floor((Date.now() - Date.parse(lastCmt.created_at)) / 1000);
        if (diffSec < cd) {
          return reply.code(429).send({ error: `Yavaş Mod aktif: Yeni yorum için ${cd - diffSec} sn beklemelisiniz.`, retryAfterSeconds: cd - diffSec });
        }
      }
    }
    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'COMMENT', contentText: body });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const post = db.prepare('SELECT id, user_id FROM posts WHERE id = ?').get(postId);
    if (!post) return reply.code(404).send({ error: 'Post bulunamadı.' });
    if (isBlockedBetween(db, request.user.id, post.user_id)) {
      return reply.code(403).send({ error: 'Bu kullanıcıyla etkileşime giremezsiniz.' });
    }

    const mod = moderateText({ text: body, userId: request.user.id });
    const status = mod.action === 'QUARANTINE' ? 'PENDING_MODERATION' : 'PUBLISHED';
    const cId = generateId('cmt');
    const now = nowIso();

    db.prepare(`
      INSERT INTO post_comments (id, post_id, user_id, body, moderation_status, risk_score, risk_reasons_json, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    `).run(cId, postId, request.user.id, body.slice(0, 500), status, mod.riskScore, JSON.stringify(mod.reasons), now);

    if (status === 'PUBLISHED') {
      db.prepare('UPDATE posts SET comments_count = comments_count + 1 WHERE id = ?').run(postId);
      emitToAll({ type: 'FEED_UPDATED', postId, action: 'COMMENTED' });
      if (post.user_id !== request.user.id) {
        await notifyUser(db, {
          userId: post.user_id,
          actorId: request.user.id,
          type: 'COMMENT',
          groupKey: `comment:${postId}`,
          title: 'Yeni Yorum',
          body: `@${request.user.username}: ${body.slice(0, 80)}`,
          entityType: 'POST',
          entityId: postId,
        });
      }
    } else {
      enqueueModeration(db, {
        entityType: 'COMMENT',
        entityId: cId,
        authorId: request.user.id,
        reasons: mod.reasons,
        riskScore: mod.riskScore,
        snapshot: { postId, body },
      });
      await notifyAdmins(db, {
        title: 'Karantina Yorumu',
        body: `@${request.user.username} yorumu filtreye takıldı.`,
        entityType: 'COMMENT',
        entityId: cId,
      });
    }

    return reply.code(201).send({
      id: cId,
      moderationStatus: status,
      quarantined: status === 'PENDING_MODERATION',
      reasons: status === 'PENDING_MODERATION' ? mod.reasons : [],
    });
  });

  fastify.delete('/api/v1/comments/:commentId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const c = db.prepare('SELECT id, post_id, user_id, moderation_status FROM post_comments WHERE id = ?').get(request.params.commentId);
    if (!c || c.moderation_status === 'DELETED_BY_USER') {
      return reply.code(404).send({ error: 'Yorum bulunamadı.' });
    }
    if (c.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu yorumu silme yetkiniz yok.' });
    }
    db.prepare("UPDATE post_comments SET moderation_status = 'DELETED_BY_USER' WHERE id = ?").run(c.id);
    if (c.moderation_status === 'PUBLISHED' || c.moderation_status === 'APPROVED') {
      db.prepare('UPDATE posts SET comments_count = MAX(0, comments_count - 1) WHERE id = ?').run(c.post_id);
    }
    emitToAll({ type: 'FEED_UPDATED', postId: c.post_id, action: 'COMMENT_DELETED' });
    return reply.send({ ok: true });
  });

  // === 24 SAATLİK HİKAYELER (STORY) ===
  fastify.get('/api/v1/stories', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const items = db.prepare(`
      SELECT s.id, s.user_id, s.caption, s.url, s.expires_at, s.created_at, u.username, u.display_name, u.avatar_url, u.custom_badge,
             EXISTS(SELECT 1 FROM story_views sv WHERE sv.story_id = s.id AND sv.viewer_id = ?) AS viewed_by_me
      FROM stories s
      JOIN users u ON u.id = s.user_id
      WHERE s.moderation_status IN ('PUBLISHED', 'APPROVED')
        AND s.expires_at > ?
        AND u.status = 'ACTIVE'
        AND s.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
        AND s.user_id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)
        AND s.user_id NOT IN (SELECT muted_id FROM user_mutes WHERE muter_id = ?)
      ORDER BY viewed_by_me ASC, s.created_at DESC
      LIMIT 60
    `).all(uid, nowIso(), uid, uid, uid);
    return reply.send({ items });
  });

  fastify.post('/api/v1/stories', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    if (!request.isMultipart()) {
      return reply.code(400).send({ error: 'Hikaye için fotoğraf yüklemelisiniz.' });
    }
    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'STORY' });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    let caption = '';
    let buf = null;
    for await (const part of request.parts()) {
      if (part.type === 'file' && !buf) buf = await part.toBuffer();
      else if (part.fieldname === 'caption') caption = String(part.value || '');
    }
    if (!buf) return reply.code(400).send({ error: 'Fotoğraf eksik.' });

    const textMod = moderateText({ text: caption, userId: request.user.id });
    let img;
    try {
      img = await processAndSaveImage({ buffer: buf, category: 'stories', db });
    } catch (err) {
      return reply.code(err.statusCode || 400).send({ error: err.message });
    }
    const risk = Math.max(textMod.riskScore, img.nsfwResult.riskScore);
    const reasons = [...textMod.reasons, ...img.nsfwResult.reasons];
    const status = risk >= 0.6 ? 'PENDING_MODERATION' : 'PUBLISHED';

    const sId = generateId('sty');
    const now = nowIso();
    const expiresAt = addHoursIso(24);
    db.prepare(`
      INSERT INTO stories (id, user_id, caption, file_path, url, size_bytes, moderation_status, expires_at, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(sId, request.user.id, caption.trim().slice(0, 140), img.filePath, img.url, img.sizeBytes, status, expiresAt, now);

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'STORY',
        entityId: sId,
        authorId: request.user.id,
        reasons,
        riskScore: risk,
        snapshot: { caption, url: img.url },
      });
    } else {
      emitToAll({ type: 'STORY_UPDATED', storyId: sId });
    }
    return reply.code(201).send({ id: sId, url: img.url, expiresAt, moderationStatus: status });
  });


  // V2.3: Hikayeye Yanıt (DM olarak hikaye sahibine iletilir)
  fastify.post('/api/v1/stories/:storyId/reply', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const text = String((request.body && request.body.body) || '').trim();
    if (!text) return reply.code(400).send({ error: 'Yanıt metni boş olamaz.' });

    const story = db.prepare("SELECT * FROM stories WHERE id = ? AND moderation_status IN ('PUBLISHED','APPROVED') AND expires_at > ?")
      .get(request.params.storyId, nowIso());
    if (!story) return reply.code(404).send({ error: 'Hikaye bulunamadı veya süresi doldu.' });
    if (story.user_id === uid) return reply.code(400).send({ error: 'Kendi hikayenize yanıt veremezsiniz.' });
    if (isBlockedBetween(db, uid, story.user_id)) {
      return reply.code(403).send({ error: 'Engelleme nedeniyle bu kullanıcıya yanıt gönderilemez.' });
    }

    const spam = await checkAntiSpam(db, { userId: uid, ip: request.ip, actionType: 'DM', contentText: text });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }
    const mod = moderateText({ text, userId: uid, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({
        error: 'Yanıtınız topluluk kurallarına aykırı içerik nedeniyle engellendi.',
        reasons: mod.reasons,
      });
    }

    const [a, b] = [uid, story.user_id].sort();
    const now = nowIso();
    let thread = db.prepare('SELECT id FROM dm_threads WHERE user_a_id = ? AND user_b_id = ?').get(a, b);
    if (!thread) {
      const tId = generateId('dmt');
      db.prepare('INSERT INTO dm_threads (id, user_a_id, user_b_id, last_message_at, created_at) VALUES (?, ?, ?, ?, ?)')
        .run(tId, a, b, now, now);
      thread = { id: tId };
    } else {
      db.prepare('UPDATE dm_threads SET last_message_at = ? WHERE id = ?').run(now, thread.id);
    }

    const msgBody = `[Hikaye Yanıtı] ${text.slice(0, 500)}`;
    const msgId = generateId('dmm');
    db.prepare('INSERT INTO dm_messages (id, thread_id, sender_id, body, is_read, created_at) VALUES (?, ?, ?, ?, 0, ?)')
      .run(msgId, thread.id, uid, msgBody, now);

    emitToUser(story.user_id, {
      type: 'DM_MESSAGE',
      message: {
        id: msgId,
        threadId: thread.id,
        thread_id: thread.id,
        sender_id: uid,
        senderId: uid,
        sender_username: request.user.username,
        body: msgBody,
        created_at: now,
      },
    });
    await notifyUser(db, {
      userId: story.user_id,
      actorId: uid,
      type: 'DM',
      groupKey: `dm:${thread.id}`,
      title: `@${request.user.username} hikayene yanıt verdi`,
      body: text.slice(0, 80),
      entityType: 'DM',
      entityId: thread.id,
    });
    return reply.code(201).send({ ok: true, threadId: thread.id, messageId: msgId });
  });

  fastify.delete('/api/v1/stories/:storyId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const st = db.prepare('SELECT id, user_id, file_path, moderation_status FROM stories WHERE id = ?').get(request.params.storyId);
    if (!st || st.moderation_status === 'DELETED_BY_USER') {
      return reply.code(404).send({ error: 'Hikaye bulunamadı.' });
    }
    if (st.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu hikayeyi silme yetkiniz yok.' });
    }
    if (st.file_path) safeUnlink(st.file_path);
    db.prepare("UPDATE stories SET moderation_status = 'DELETED_BY_USER' WHERE id = ?").run(st.id);
    emitToAll({ type: 'FEED_UPDATED', action: 'STORY_DELETED', storyId: st.id });
    return reply.send({ ok: true });
  });

  // v3.0.0: Post Görüntülenme Sayacı (Herkese sadece sayı görünür, kişi listesi yok)
  fastify.post('/api/v1/posts/:postId/view', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const post = db.prepare('SELECT id, view_count FROM posts WHERE id = ?').get(request.params.postId);
    if (!post) return reply.code(404).send({ error: 'Post bulunamadı.' });
    const ins = db.prepare('INSERT OR IGNORE INTO post_views (post_id, viewer_id, viewed_at) VALUES (?, ?, ?)')
      .run(post.id, request.user.id, nowIso());
    if (ins.changes > 0) {
      db.prepare('UPDATE posts SET view_count = COALESCE(view_count, 0) + 1 WHERE id = ?').run(post.id);
    }
    const updated = db.prepare('SELECT COALESCE(view_count, 0) AS viewCount FROM posts WHERE id = ?').get(post.id);
    return reply.send({ ok: true, viewCount: updated.viewCount });
  });

  // v3.0.0: Hikaye Görüntüleme Kaydı
  fastify.post('/api/v1/stories/:storyId/view', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const st = db.prepare("SELECT id, user_id FROM stories WHERE id = ? AND moderation_status != 'DELETED_BY_USER'").get(request.params.storyId);
    if (!st) return reply.code(404).send({ error: 'Hikaye bulunamadı.' });
    db.prepare('INSERT OR IGNORE INTO story_views (story_id, viewer_id, viewed_at) VALUES (?, ?, ?)')
      .run(st.id, request.user.id, nowIso());
    const cnt = db.prepare('SELECT COUNT(*) AS c FROM story_views WHERE story_id = ? AND viewer_id != ?').get(st.id, st.user_id).c;
    return reply.send({ ok: true, viewCount: cnt });
  });

  // v3.0.0: Hikayeyi Gören Kişiler Listesi (Yalnızca Hikaye Sahibi görebilir)
  fastify.get('/api/v1/stories/:storyId/viewers', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const st = db.prepare("SELECT id, user_id FROM stories WHERE id = ? AND moderation_status != 'DELETED_BY_USER'").get(request.params.storyId);
    if (!st) return reply.code(404).send({ error: 'Hikaye bulunamadı.' });
    if (st.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Hikayeyi görenleri yalnızca hikaye sahibi görebilir.' });
    }
    const viewers = db.prepare(`
      SELECT sv.viewer_id AS id, sv.viewed_at AS viewedAt, u.username, u.display_name AS displayName, u.avatar_url AS avatarUrl
      FROM story_views sv
      JOIN users u ON u.id = sv.viewer_id
      WHERE sv.story_id = ? AND sv.viewer_id != ?
      ORDER BY sv.viewed_at DESC
    `).all(st.id, st.user_id);
    return reply.send({ viewCount: viewers.length, viewers });
  });

  // === HIZLI ARAMA (KULLANICI ADI & #ETİKET) ===
  fastify.get('/api/v1/search', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const q = String(request.query.q || '').trim();
    if (q.length < 2) return reply.send({ users: [], posts: [] });
    const like = `%${q.toLowerCase()}%`;
    const uid = request.user.id;

    const users = db.prepare(`
      SELECT id, username, display_name, custom_badge, dorm_name, block_room, bio, avatar_url
      FROM users
      WHERE status = 'ACTIVE'
        AND (LOWER(username) LIKE ? OR LOWER(display_name) LIKE ?)
        AND id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
        AND id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)
      LIMIT 20
    `).all(like, like, uid, uid);

    const posts = db.prepare(`
      SELECT p.id, p.user_id, p.caption, p.hashtags, p.likes_count, p.created_at, u.username, u.display_name, u.avatar_url, u.custom_badge
      FROM posts p
      JOIN users u ON u.id = p.user_id
      WHERE p.moderation_status IN ('PUBLISHED', 'APPROVED')
        AND (LOWER(p.hashtags) LIKE ? OR LOWER(p.caption) LIKE ?)
        AND p.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
      ORDER BY p.created_at DESC
      LIMIT 20
    `).all(like, like, uid);

    return reply.send({ users, posts });
  });

  // === ŞİKAYET ET (PANELTAGRAM'A ANLIK DÜŞER) ===
  fastify.post('/api/v1/reports', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { entityType, entityId, reason } = request.body || {};
    const allowedTypes = ['POST', 'COMMENT', 'LISTING', 'GEL', 'USER', 'MENU_COMMENT', 'LOST_FOUND'];
    if (!allowedTypes.includes(entityType) || !entityId || !reason) {
      return reply.code(400).send({ error: 'Şikayet türü, hedef kimlik ve neden zorunludur.' });
    }
    const db = getDb();
    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'REPORT' });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const rId = generateId('rep');
    db.prepare(`
      INSERT INTO reports (id, reporter_id, entity_type, entity_id, reason, status, created_at)
      VALUES (?, ?, ?, ?, ?, 'OPEN', ?)
    `).run(rId, request.user.id, entityType, entityId, String(reason).slice(0, 300), nowIso());

    emitToAdmins({ type: 'ADMIN_REPORT_NEW', reportId: rId, entityType, entityId });
    await notifyAdmins(db, {
      title: 'Yeni Kullanıcı Şikayeti',
      body: `@${request.user.username} bir ${entityType} içeriğini şikayet etti: ${String(reason).slice(0, 60)}`,
      entityType: 'REPORT',
      entityId: rId,
    });
    return reply.code(201).send({ id: rId, ok: true });
  });

  // === ENGELLEME VE SUSTURMA ===
  fastify.post('/api/v1/users/:targetId/block', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { targetId } = request.params;
    if (targetId === request.user.id) return reply.code(400).send({ error: 'Kendinizi engelleyemezsiniz.' });
    const target = db.prepare('SELECT id FROM users WHERE id = ?').get(targetId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    const ex = db.prepare('SELECT 1 FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?').get(request.user.id, targetId);
    if (ex) {
      db.prepare('DELETE FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?').run(request.user.id, targetId);
      return reply.send({ blocked: false });
    }
    db.prepare('INSERT INTO user_blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?)').run(request.user.id, targetId, nowIso());
    return reply.send({ blocked: true });
  });

  fastify.post('/api/v1/users/:targetId/follow', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const targetId = request.params.targetId;
    if (targetId === request.user.id) return reply.code(400).send({ error: 'Kendinizi takip edemezsiniz.' });
    const target = db.prepare('SELECT id FROM users WHERE id = ?').get(targetId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    const ex = db.prepare('SELECT 1 FROM user_follows WHERE follower_id = ? AND following_id = ?').get(request.user.id, targetId);
    if (ex) {
      db.prepare('DELETE FROM user_follows WHERE follower_id = ? AND following_id = ?').run(request.user.id, targetId);
      return reply.send({ following: false });
    }
    db.prepare('INSERT INTO user_follows (follower_id, following_id, created_at) VALUES (?, ?, ?)').run(request.user.id, targetId, nowIso());
    return reply.send({ following: true });
  });

  fastify.post('/api/v1/users/:targetId/mute', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { targetId } = request.params;
    if (targetId === request.user.id) return reply.code(400).send({ error: 'Kendinizi susturamazsınız.' });
    const target = db.prepare('SELECT id FROM users WHERE id = ?').get(targetId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    const ex = db.prepare('SELECT 1 FROM user_mutes WHERE muter_id = ? AND muted_id = ?').get(request.user.id, targetId);
    if (ex) {
      db.prepare('DELETE FROM user_mutes WHERE muter_id = ? AND muted_id = ?').run(request.user.id, targetId);
      return reply.send({ muted: false });
    }
    db.prepare('INSERT INTO user_mutes (muter_id, muted_id, created_at) VALUES (?, ?, ?)').run(request.user.id, targetId, nowIso());
    return reply.send({ muted: true });
  });

  fastify.get('/api/v1/users/me/blocked', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT u.id, u.username, u.display_name, u.avatar_url, ub.created_at AS blocked_at
      FROM user_blocks ub JOIN users u ON u.id = ub.blocked_id
      WHERE ub.blocker_id = ?
      ORDER BY ub.created_at DESC
    `).all(request.user.id);
    return reply.send({ items });
  });

  // === GRUPLANMIŞ BİLDİRİMLER ===
  fastify.get('/api/v1/me/unread-counts', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const notifRow = db.prepare(`
      SELECT COUNT(*) AS c
      FROM notifications
      WHERE user_id = ?
        AND is_read = 0
        AND type NOT IN ('ADMIN_ALERT', 'REPORT', 'ADMIN_REPORT_NEW', 'ADMIN_MODERATION')
        AND COALESCE(entity_type, '') NOT IN ('REPORT', 'MODERATION')
    `).get(uid);
    let dmUnread = 0;
    try {
      const dmRow = db.prepare(`
        SELECT COUNT(*) AS c
        FROM dm_messages m
        JOIN dm_threads t ON t.id = m.thread_id
        WHERE (t.user_a_id = ? OR t.user_b_id = ?)
          AND m.sender_id != ?
          AND m.is_read = 0
          AND m.deleted_at IS NULL
      `).get(uid, uid, uid);
      dmUnread = dmRow ? Number(dmRow.c) : 0;
    } catch {
      dmUnread = 0;
    }
    return reply.send({
      unreadNotifications: notifRow ? Number(notifRow.c) : 0,
      unreadDmMessages: dmUnread,
    });
  });

  fastify.get('/api/v1/notifications', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const limit = Math.min(100, Math.max(10, Number(request.query.limit || 80)));
    const before = request.query.before ? String(request.query.before).trim() : null;
    const rows = before
      ? db.prepare(`
          SELECT n.*, u.username AS actor_username
          FROM notifications n
          LEFT JOIN users u ON u.id = n.actor_id
          WHERE n.user_id = ?
            AND n.created_at < ?
            AND n.type NOT IN ('ADMIN_ALERT', 'REPORT', 'ADMIN_REPORT_NEW', 'ADMIN_MODERATION')
            AND COALESCE(n.entity_type, '') NOT IN ('REPORT', 'MODERATION')
          ORDER BY n.created_at DESC
          LIMIT ?
        `).all(request.user.id, before, limit)
      : db.prepare(`
          SELECT n.*, u.username AS actor_username
          FROM notifications n
          LEFT JOIN users u ON u.id = n.actor_id
          WHERE n.user_id = ?
            AND n.type NOT IN ('ADMIN_ALERT', 'REPORT', 'ADMIN_REPORT_NEW', 'ADMIN_MODERATION')
            AND COALESCE(n.entity_type, '') NOT IN ('REPORT', 'MODERATION')
          ORDER BY n.created_at DESC
          LIMIT ?
        `).all(request.user.id, limit);

    const grouped = new Map();
    for (const r of rows) {
      if (!grouped.has(r.group_key)) {
        grouped.set(r.group_key, {
          id: r.id,
          type: r.type,
          groupKey: r.group_key,
          title: r.title,
          body: r.body,
          entityType: r.entity_type,
          entityId: r.entity_id,
          isRead: Boolean(r.is_read),
          count: 1,
          actors: r.actor_username ? [r.actor_username] : [],
          createdAt: r.created_at,
        });
      } else {
        const g = grouped.get(r.group_key);
        g.count += 1;
        if (r.actor_username && !g.actors.includes(r.actor_username)) g.actors.push(r.actor_username);
        if (g.type === 'LIKE' && g.actors.length > 1) {
          g.body = `@${g.actors[0]} ve ${g.actors.length - 1} kişi gönderini beğendi.`;
        }
      }
    }
    const outItems = [...grouped.values()];
    const nextCursor = rows.length > 0 ? rows[rows.length - 1].created_at : null;
    return reply.send({ items: outItems, nextCursor });
  });

  fastify.post('/api/v1/notifications/read-all', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    db.prepare('UPDATE notifications SET is_read = 1 WHERE user_id = ?').run(request.user.id);
    return reply.send({ ok: true });
  });

  // === DM (ANLIK WEBSOCKET + ANTI-SPAM + SOHBET BAŞLATMA + KAÇIRILAN MESAJ SENKRONU) ===
  fastify.get('/api/v1/dm/threads', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const rows = db.prepare(`
      SELECT t.*,
        CASE WHEN t.user_a_id = ? THEN u2.id ELSE u1.id END AS peer_id,
        CASE WHEN t.user_a_id = ? THEN u2.username ELSE u1.username END AS peer_username,
        CASE WHEN t.user_a_id = ? THEN u2.display_name ELSE u1.display_name END AS peer_display_name,
        CASE WHEN t.user_a_id = ? THEN u2.avatar_url ELSE u1.avatar_url END AS peer_avatar_url,
        (SELECT body FROM dm_messages m WHERE m.thread_id = t.id AND m.deleted_at IS NULL ORDER BY m.created_at DESC LIMIT 1) AS last_message,
        (SELECT COUNT(*) FROM dm_messages m WHERE m.thread_id = t.id AND m.sender_id != ? AND m.is_read = 0 AND m.deleted_at IS NULL) AS unread_count
      FROM dm_threads t
      JOIN users u1 ON u1.id = t.user_a_id
      JOIN users u2 ON u2.id = t.user_b_id
      WHERE t.user_a_id = ? OR t.user_b_id = ?
      ORDER BY t.last_message_at DESC
    `).all(uid, uid, uid, uid, uid, uid, uid);
    return reply.send({ items: rows });
  });

  // Profilden "Mesaj Gönder" butonu için sohbeti başlat veya mevcut olanı döndür
  fastify.post('/api/v1/dm/start', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { recipientId } = request.body || {};
    if (!recipientId) return reply.code(400).send({ error: 'Alıcı kimliği gerekli.' });
    if (recipientId === request.user.id) return reply.code(400).send({ error: 'Kendinizle sohbet başlatamazsınız.' });
    const db = getDb();
    if (isBlockedBetween(db, request.user.id, recipientId)) {
      return reply.code(403).send({ error: 'Engelleme nedeniyle bu kullanıcıyla sohbet başlatılamaz.' });
    }
    const peer = db.prepare("SELECT id, username, display_name, avatar_url FROM users WHERE id = ? AND status = 'ACTIVE'").get(recipientId);
    if (!peer) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });

    const [a, b] = [request.user.id, recipientId].sort();
    const now = nowIso();
    let thread = db.prepare('SELECT id FROM dm_threads WHERE user_a_id = ? AND user_b_id = ?').get(a, b);
    if (!thread) {
      const tId = generateId('dmt');
      db.prepare('INSERT INTO dm_threads (id, user_a_id, user_b_id, last_message_at, created_at) VALUES (?, ?, ?, ?, ?)')
        .run(tId, a, b, now, now);
      thread = { id: tId };
    }
    return reply.send({ threadId: thread.id, peer });
  });

  fastify.post('/api/v1/dm/send', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { recipientId, body, clientMessageId = null, replyToId = null } = request.body || {};
    const text = String(body || '').trim();
    if (!recipientId || !text) return reply.code(400).send({ error: 'Alıcı ve mesaj metni gereklidir.' });
    if (recipientId === request.user.id) return reply.code(400).send({ error: 'Kendinize mesaj atamazsınız.' });

    const db = getDb();
    const recipient = db.prepare("SELECT id FROM users WHERE id = ? AND status = 'ACTIVE'").get(recipientId);
    if (!recipient) return reply.code(404).send({ error: 'Alıcı kullanıcı bulunamadı.' });
    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'DM', contentText: text });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    if (isBlockedBetween(db, request.user.id, recipientId)) {
      return reply.code(403).send({ error: 'Engelleme nedeniyle bu kullanıcıya mesaj gönderilemez.' });
    }

    const mod = moderateText({ text, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({
        error: 'Mesajınız topluluk kurallarına aykırı içerik (küfür, telefon numarası, link veya reklam) nedeniyle engellendi.',
        reasons: mod.reasons,
      });
    }

    const [a, b] = [request.user.id, recipientId].sort();
    const now = nowIso();
    let thread = db.prepare('SELECT id FROM dm_threads WHERE user_a_id = ? AND user_b_id = ?').get(a, b);
    if (!thread) {
      const tId = generateId('dmt');
      db.prepare('INSERT INTO dm_threads (id, user_a_id, user_b_id, last_message_at, created_at) VALUES (?, ?, ?, ?, ?)')
        .run(tId, a, b, now, now);
      thread = { id: tId };
    } else {
      db.prepare('UPDATE dm_threads SET last_message_at = ? WHERE id = ?').run(now, thread.id);
    }

    let cleanReplyId = replyToId ? String(replyToId).trim() : null;
    let replyPreview = null;
    if (cleanReplyId) {
      const orig = db.prepare(`
        SELECT m.id, m.body, u.username AS sender_username, u.display_name AS sender_name
        FROM dm_messages m JOIN users u ON u.id = m.sender_id
        WHERE m.id = ? AND m.thread_id = ? AND m.deleted_at IS NULL
      `).get(cleanReplyId, thread.id);
      if (orig) replyPreview = orig;
      else cleanReplyId = null;
    }

    const msgId = generateId('dmm');
    db.prepare('INSERT INTO dm_messages (id, thread_id, sender_id, body, reply_to_id, is_read, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)')
      .run(msgId, thread.id, request.user.id, text.slice(0, 600), cleanReplyId, now);

    const payload = {
      id: msgId,
      clientMessageId,
      threadId: thread.id,
      thread_id: thread.id,
      sender_id: request.user.id,
      senderId: request.user.id,
      sender_username: request.user.username,
      senderUsername: request.user.username,
      body: text.slice(0, 600),
      reply_to_id: cleanReplyId,
      reply_body: replyPreview ? replyPreview.body : null,
      reply_sender_name: replyPreview ? (replyPreview.sender_name || replyPreview.sender_username) : null,
      created_at: now,
      createdAt: now,
    };

    emitToUser(recipientId, { type: 'DM_NEW', message: payload });
    emitToUser(request.user.id, { type: 'DM_NEW', message: payload });

    await notifyUser(db, {
      userId: recipientId,
      actorId: request.user.id,
      type: 'DM',
      groupKey: `dm:${thread.id}`,
      title: `@${request.user.username}`,
      body: text.slice(0, 80),
      entityType: 'DM',
      entityId: thread.id,
    });

    return reply.code(201).send(payload);
  });

  fastify.get('/api/v1/dm/threads/:threadId/messages', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const thread = db.prepare('SELECT * FROM dm_threads WHERE id = ?').get(request.params.threadId);
    if (!thread || (thread.user_a_id !== request.user.id && thread.user_b_id !== request.user.id)) {
      return reply.code(404).send({ error: 'Sohbet bulunamadı.' });
    }
    const since = request.query.since ? String(request.query.since) : null;
    const before = request.query.before ? String(request.query.before) : null;
    const limit = Math.min(150, Math.max(10, Number(request.query.limit || 150)));
    let items;
    const baseSelect = `
      SELECT m.*, u.username AS sender_username,
             rm.body AS reply_body, COALESCE(ru.display_name, ru.username) AS reply_sender_name
      FROM dm_messages m
      JOIN users u ON u.id = m.sender_id
      LEFT JOIN dm_messages rm ON rm.id = m.reply_to_id AND rm.deleted_at IS NULL
      LEFT JOIN users ru ON ru.id = rm.sender_id
    `;
    if (since) {
      items = db.prepare(`${baseSelect} WHERE m.thread_id = ? AND m.deleted_at IS NULL AND m.created_at > ? ORDER BY m.created_at ASC LIMIT ?`).all(thread.id, since, limit);
    } else if (before) {
      items = db.prepare(`${baseSelect} WHERE m.thread_id = ? AND m.deleted_at IS NULL AND m.created_at < ? ORDER BY m.created_at DESC LIMIT ?`).all(thread.id, before, limit).reverse();
    } else {
      items = db.prepare(`${baseSelect} WHERE m.thread_id = ? AND m.deleted_at IS NULL ORDER BY m.created_at DESC LIMIT ?`).all(thread.id, limit).reverse();
    }

    db.prepare('UPDATE dm_messages SET is_read = 1 WHERE thread_id = ? AND sender_id != ?').run(thread.id, request.user.id);
    const nextCursor = items.length > 0 ? items[0].created_at : null;
    return reply.send({ items, nextCursor });
  });

  fastify.delete('/api/v1/dm/threads/:threadId/messages/:messageId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const thread = db.prepare('SELECT * FROM dm_threads WHERE id = ?').get(request.params.threadId);
    if (!thread || (thread.user_a_id !== request.user.id && thread.user_b_id !== request.user.id && !['SUPER_ADMIN', 'MODERATOR'].includes(request.user.role))) {
      return reply.code(404).send({ error: 'Sohbet bulunamadı.' });
    }
    const msg = db.prepare('SELECT * FROM dm_messages WHERE id = ? AND thread_id = ? AND deleted_at IS NULL').get(request.params.messageId, thread.id);
    if (!msg) return reply.code(404).send({ error: 'Mesaj bulunamadı.' });
    if (msg.sender_id !== request.user.id && !['SUPER_ADMIN', 'MODERATOR'].includes(request.user.role)) {
      return reply.code(403).send({ error: 'Yalnızca kendi mesajınızı silebilirsiniz.' });
    }
    db.prepare('UPDATE dm_messages SET deleted_at = ? WHERE id = ?').run(nowIso(), msg.id);
    emitToUser(thread.user_a_id, { type: 'DM_DELETED', threadId: thread.id, messageId: msg.id });
    emitToUser(thread.user_b_id, { type: 'DM_DELETED', threadId: thread.id, messageId: msg.id });
    return reply.send({ ok: true, id: msg.id });
  });
}

module.exports = { socialRoutes, enqueueModeration };
