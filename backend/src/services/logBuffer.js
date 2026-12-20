// Eski telefon RAM'ini yormayan 100 kayıtlık hafif bellek içi istek/hata ring-buffer'ı (~20 KB)
// Hassas URL parametreleri (token, ticket, secret, code, sig, key, password) otomatik maskelenir.
const MAX_LOGS = 100;
const logs = [];

const SENSITIVE_QS_RE = /([?&](?:token|ticket|secret|code|password|key|sig|access_token|refresh_token)=)[^&#]*/gi;
const BEARER_RE = /Bearer\s+[A-Za-z0-9._-]+/gi;

function redactUrl(rawUrl) {
  return String(rawUrl || '').replace(SENSITIVE_QS_RE, '$1[REDACTED]');
}

function redactMessage(rawMsg) {
  return String(rawMsg || '').replace(BEARER_RE, 'Bearer [REDACTED]').slice(0, 240);
}

function pushLog({ level = 'INFO', method = '', url = '', statusCode = 200, message = '' }) {
  logs.unshift({
    ts: new Date().toISOString(),
    level,
    method,
    url: redactUrl(url),
    statusCode,
    message: redactMessage(message),
  });
  if (logs.length > MAX_LOGS) logs.length = MAX_LOGS;
}

function getRecentLogs(limit = 60) {
  return logs.slice(0, Math.min(MAX_LOGS, Number(limit) || 60));
}

module.exports = { pushLog, getRecentLogs, redactUrl, redactMessage };
