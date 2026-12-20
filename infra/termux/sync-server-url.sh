#!/data/data/com.termux/files/usr/bin/bash
# Salyasümükoğulları Studio — 0 TL Otomatik Sunucu Adresi Güncelleyici
# Cloudflare Tunnel adresi değiştiğinde Telegram Webhook + GitHub server.json dosyasını otomatik günceller.
# Kullanım: Termux'ta backend/.env içine GITHUB_TOKEN=ghp_... eklerseniz server.json otomatik güncellenir.

set -e
ENV_FILE="$HOME/kyktagram/backend/.env"
if [ ! -f "$ENV_FILE" ] && [ -f "$HOME/kyktagram-ecosystem/backend/.env" ]; then
  ENV_FILE="$HOME/kyktagram-ecosystem/backend/.env"
fi

URL=""
for LOG_FILE in "$HOME/cloudflared.log" "$HOME/.pm2/logs/kyktagram-tunnel-error.log"; do
  if [ -f "$LOG_FILE" ]; then
    FOUND=$(grep -o "https://[a-z0-9-]*\.trycloudflare\.com" "$LOG_FILE" 2>/dev/null | tail -n 1 || true)
    if [ -n "$FOUND" ]; then
      URL="$FOUND"
      break
    fi
  fi
done
if [ -z "$URL" ]; then
  echo "HATA: Canlı Cloudflare Tunnel adresi bulunamadı."
  exit 1
fi

echo "Canlı Tünel Adresi: $URL"

if [ -f "$ENV_FILE" ]; then
  TG_TOKEN=$(grep '^TELEGRAM_BOT_TOKEN=' "$ENV_FILE" | cut -d= -f2- | tr -d '\r"')
  TG_WEBHOOK_SECRET=$(grep '^TELEGRAM_WEBHOOK_SECRET=' "$ENV_FILE" | cut -d= -f2- | tr -d '\r"')
  GH_TOKEN=$(grep '^GITHUB_TOKEN=' "$ENV_FILE" | cut -d= -f2- | tr -d '\r"')
  GH_REPO=$(grep '^GITHUB_REPO=' "$ENV_FILE" | cut -d= -f2- | tr -d '\r"')
fi
GH_REPO="${GH_REPO:-m4nyax/kyktagram}"

# 1. Telegram Webhook güncelle
if [ -n "$TG_TOKEN" ]; then
  if [ -n "$TG_WEBHOOK_SECRET" ]; then
    curl -sS -X POST "https://api.telegram.org/bot${TG_TOKEN}/setWebhook" \
      --data-urlencode "url=${URL}/api/v1/auth/otp/telegram/webhook" \
      --data-urlencode "secret_token=${TG_WEBHOOK_SECRET}" >/dev/null
  else
    curl -sS -X POST "https://api.telegram.org/bot${TG_TOKEN}/setWebhook?url=${URL}/api/v1/auth/otp/telegram/webhook" >/dev/null
  fi
  echo "Telegram Webhook güncellendi."
fi

# 2. GitHub server.json güncelle (0 TL Sabit Adres Keşfi)
if [ -n "$GH_TOKEN" ]; then
  NOW=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  JSON_CONTENT=$(printf '{\n  "api_base_url": "%s",\n  "apiBaseUrl": "%s",\n  "dorm": "Ahmet Bican Erkek KYK",\n  "version": "5.1.1",\n  "updated_at": "%s"\n}\n' "$URL" "$URL" "$NOW")
  B64_CONTENT=$(printf '%s' "$JSON_CONTENT" | base64 | tr -d '\n')

  SHA=$(curl -sS -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${GH_REPO}/contents/server.json" | grep '"sha"' | head -n 1 | cut -d'"' -f4)

  if [ -n "$SHA" ]; then
    PAYLOAD="{\"message\":\"auto: update tunnel url\",\"content\":\"${B64_CONTENT}\",\"sha\":\"${SHA}\"}"
  else
    PAYLOAD="{\"message\":\"auto: create server.json\",\"content\":\"${B64_CONTENT}\"}"
  fi

  curl -sS -X PUT \
    -H "Authorization: Bearer ${GH_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    -d "$PAYLOAD" \
    "https://api.github.com/repos/${GH_REPO}/contents/server.json" >/dev/null
  echo "GitHub server.json güncellendi ($GH_REPO) — Tüm kullanıcılar yeni adresi otomatik alacak!"
else
  echo "Bilgi: backend/.env dosyasına GITHUB_TOKEN eklerseniz server.json da otomatik güncellenir."
fi
