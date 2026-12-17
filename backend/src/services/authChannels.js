const nodemailer = require('nodemailer');
const config = require('../config');

let transporter = null;

function getMailTransporter() {
  if (transporter) return transporter;
  if (!config.auth.gmailUser || !config.auth.gmailAppPassword) {
    return null;
  }
  transporter = nodemailer.createTransport({
    service: 'gmail',
    auth: {
      user: config.auth.gmailUser,
      pass: config.auth.gmailAppPassword,
    },
  });
  return transporter;
}

async function sendEmailOtp({ to, code, purpose = 'KYKTagram Doğrulama Kodu' }) {
  const mailer = getMailTransporter();
  if (!mailer) {
    // Geliştirme / kurulum öncesi modda sıfır hata ile loglanır
    return { sent: false, mode: 'dev_console', previewCode: code };
  }
  await mailer.sendMail({
    from: `"KYKTagram • Salyasümükoğulları Studio" <${config.auth.gmailUser}>`,
    to,
    subject: `${purpose}: ${code}`,
    text: `Merhaba,\n\nKYKTagram doğrulama kodunuz: ${code}\nBu kod 10 dakika geçerlidir. Kodu kimseyle paylaşmayın.\n\nAhmet Bican Erkek KYK — Salyasümükoğulları Studio`,
  });
  return { sent: true, mode: 'gmail_smtp' };
}

function buildTelegramDeepLink(sessionToken) {
  const bot = config.auth.telegramBotUsername || 'KYKTagramAuthBot';
  return `https://t.me/${bot}?start=verify_${sessionToken}`;
}

// Telegram Bot webhook payload işleyici (request_contact ile doğrulanmış gerçek telefon numarası)
function parseTelegramContactUpdate(update) {
  const msg = update && update.message;
  if (!msg) return null;

  // 1. /start verify_<token> mesajı geldiğinde kullanıcıya "Telefon Numaramı Paylaş" butonu dönülür
  if (typeof msg.text === 'string' && msg.text.startsWith('/start verify_')) {
    return {
      kind: 'START_VERIFY',
      chatId: String(msg.chat.id),
      sessionToken: msg.text.replace('/start verify_', '').trim(),
    };
  }

  // 2. Kullanıcı Telegram'ın doğruladığı gerçek telefon kartını paylaştığında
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

module.exports = {
  sendEmailOtp,
  buildTelegramDeepLink,
  parseTelegramContactUpdate,
  sendTelegramRequestContactPrompt,
};
