const { initDatabase, getDb, closeDatabase } = require('../db/database');
const { runBackup } = require('./health');

function main() {
  initDatabase();
  try {
    const res = runBackup(getDb());
    console.log(`[BACKUP OK] ${res.backupFile} (${res.createdAt})`);
  } finally {
    closeDatabase();
  }
}

if (require.main === module) {
  main();
}

module.exports = { main };
