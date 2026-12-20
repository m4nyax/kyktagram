const nodemailer = require('nodemailer');
const config = require('../config');

function createMailTransporter() {
  if (!config.auth.gmailUser || !config.auth.gmailAppPassword) {
    return null;
  }
  return nodemailer.createTransport({
    host: 'smtp.gmail.com',
    port: 465,
    secure: true,
    family: 4,
    connectionTimeout: 8000,
    greetingTimeout: 8000,
    socketTimeout: 10000,
    auth: {
      user: config.auth.gmailUser,
      pass: config.auth.gmailAppPassword,
    },
  });
}

async function sendEmailOtp({ to, code, purpose = 'KYKTagram Doğrulama Kodu' }) {
  const mailer = createMailTransporter();
  if (!mailer) {
    return { sent: false, mode: 'dev_console', previewCode: code };
  }
  try {
    await mailer.sendMail({
      from: `"KYKTagram • Salyasümükoğulları Studio" <${config.auth.gmailUser}>`,
      to,
      subject: `${purpose}: ${code}`,
      text: `Merhaba,\n\nKYKTagram doğrulama kodunuz: ${code}\nBu kod 15 dakika geçerlidir. Kodu kimseyle paylaşmayın.\n\nAhmet Bican Erkek KYK — Salyasümükoğulları Studio`,
    });
    return { sent: true, mode: 'gmail_smtp' };
  } finally {
    try { mailer.close(); } catch {}
  }
}

function buildTelegramDeepLink(sessionToken) {
  const bot = config.auth.telegramBotUsername || 'kyktagram_bot';
  return `https://t.me/${bot}?start=verify_${sessionToken}`;
}

function parseTelegramContactUpdate(update) {
  const msg = update && update.message;
  if (!msg) return null;

  if (typeof msg.text === 'string' && msg.text.startsWith('/start verify_')) {
    return {
      kind: 'START_VERIFY',
      chatId: String(msg.chat.id),
      sessionToken: msg.text.replace('/start verify_', '').trim(),
    };
  }

  if (typeof msg.text === 'string' && (msg.text.trim() === '/adminbagla' || msg.text.trim().startsWith('/adminbagla '))) {
    const parts = msg.text.trim().split(/\s+/);
    return {
      kind: 'ADMIN_BIND',
      chatId: String(msg.chat.id),
      bindSecret: parts[1] || '',
    };
  }

  if (msg.contact && msg.contact.phone_number && msg.from && msg.contact.user_id === msg.from.id) {
    let phone = String(msg.contact.phone_number).replace(/[^0-9+]/g, '');
    if (!phone.startsWith('+')) phone = `+${phone}`;
    return {
      kind: 'CONTACT_SHARED',
      chatId: String(msg.chat.id),
      phoneE164: phone,
    };
  }
  return null;
}

async function sendTelegramRequestContactPrompt(chatId) {
  if (!config.auth.telegramBotToken) return { sent: false, mode: 'not_configured' };
  const url = `https://api.telegram.org/bot${config.auth.telegramBotToken}/sendMessage`;
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      chat_id: chatId,
      text: 'KYKTagram hesabınızı 0 TL ile doğrulamak için aşağıdaki butona basarak telefon numaranızı tek dokunuşla paylaşın.',
      reply_markup: {
        keyboard: [[{ text: 'Telefon Numaramı Doğrula', request_contact: true }]],
        resize_keyboard: true,
        one_time_keyboard: true,
      },
    }),
  });
  return { sent: res.ok };
}

async function sendTelegramText(chatId, text, { parseMode = null } = {}) {
  if (!config.auth.telegramBotToken || !chatId) return { sent: false, mode: 'not_configured' };
  try {
    const url = `https://api.telegram.org/bot${config.auth.telegramBotToken}/sendMessage`;
    const body = { chat_id: String(chatId), text: String(text) };
    if (parseMode) body.parse_mode = parseMode;
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    return { sent: res.ok, status: res.status };
  } catch (err) {
    return { sent: false, error: err.message };
  }
}

module.exports = {
  sendEmailOtp,
  buildTelegramDeepLink,
  parseTelegramContactUpdate,
  sendTelegramRequestContactPrompt,
  sendTelegramText,
};
