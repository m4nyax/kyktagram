#!/data/data/com.termux/files/usr/bin/bash
set -e

echo "=================================================="
echo " KYKTagram Sunucu Kurulumu (0 TL • Termux)"
echo " Ahmet Bican Erkek KYK • Salyasümükoğulları Studio"
echo "=================================================="

pkg update -y && pkg upgrade -y
pkg install -y nodejs-lts sqlite cloudflared termux-api python make clang

npm install -g pm2

PROJECT_DIR="$HOME/kyktagram/backend"
if [ ! -d "$PROJECT_DIR" ] && [ -d "$HOME/kyktagram-ecosystem/backend" ]; then
  PROJECT_DIR="$HOME/kyktagram-ecosystem/backend"
fi
if [ ! -d "$PROJECT_DIR" ]; then
  echo "HATA: $PROJECT_DIR bulunamadı. Önce proje klasörünü $HOME/kyktagram içine kopyalayın."
  exit 1
fi

cd "$PROJECT_DIR"
if [ ! -f ".env" ]; then
  cp .env.example .env
  echo "[!] .env dosyası oluşturuldu. Lütfen nano .env ile JWT, Telegram, Gmail ve Admin şifresini güncelleyin."
fi

npm install --omit=dev

# pm2 ile arka plan başlatma
pm2 delete kyktagram-api 2>/dev/null || true
pm2 start src/server.js --name kyktagram-api --max-memory-restart 350M
pm2 save

# Elektrik/yeniden başlatma sonrası otomatik açılış (Termux:Boot uygulaması F-Droid'den kurulmalıdır)
mkdir -p "$HOME/.termux/boot"
cat << 'EOF' > "$HOME/.termux/boot/start-kyktagram.sh"
#!/data/data/com.termux/files/usr/bin/sh
termux-wake-lock
pm2 resurrect
# Cloudflare Named Tunnel (veya geçici Quick Tunnel)
if [ -f "$HOME/.cloudflared/config.yml" ]; then
  cloudflared tunnel run >> "$HOME/cloudflared.log" 2>&1 &
else
  cloudflared tunnel --url http://127.0.0.1:3000 >> "$HOME/cloudflared.log" 2>&1 &
fi
EOF
chmod +x "$HOME/.termux/boot/start-kyktagram.sh"

echo ""
echo "Kurulum tamamlandı!"
echo "Yerel durum sayfası: http://127.0.0.1:3000/local-status"
echo "Hızlı ücretsiz HTTPS tüneli başlatmak için:"
echo "  cloudflared tunnel --url http://127.0.0.1:3000"
