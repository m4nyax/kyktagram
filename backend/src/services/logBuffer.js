// Eski telefon RAM'ini yormayan 100 kayıtlık hafif bellek içi istek/hata ring-buffer'ı (~20 KB)
const MAX_LOGS = 100;
const logs = [];

function pushLog({ level = 'INFO', method = '', url = '', statusCode = 200, message = '' }) {
  logs.unshift({
    ts: new Date().toISOString(),
    level,
    method,
    url,
    statusCode,
    message: String(message || '').slice(0, 240),
  });
  if (logs.length > MAX_LOGS) logs.length = MAX_LOGS;
}

function getRecentLogs(limit = 60) {
  return logs.slice(0, Math.min(MAX_LOGS, Number(limit) || 60));
}

module.exports = { pushLog, getRecentLogs };
