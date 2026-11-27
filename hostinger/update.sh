#!/bin/bash
# อัปเดตเฉพาะหน้าเว็บ (index.html + libs) บน dashboard.ikssa.io — ใช้หลังแก้หน้าเว็บ
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
WEB=/var/www/iks-dashboard-web
[ -d "$WEB" ] || { echo "❌ ไม่พบ $WEB — รัน deploy.sh ก่อน"; exit 1; }
cp -a "$WEB/index.html" "$WEB/index.html.bak-$(date +%F_%H%M)"
cp -a "$SRC/site/." "$WEB/"
chown -R www-data:www-data "$WEB"
find "$WEB" -type d -exec chmod 755 {} \; ; find "$WEB" -type f -exec chmod 644 {} \;
# เก็บ backup หน้าเว็บย้อนหลังไว้ 10 ชุด
ls -1t "$WEB"/index.html.bak-* 2>/dev/null | tail -n +11 | xargs -r rm -f
curl -s -o /dev/null -w "หน้าเว็บ HTTP %{http_code}\n" https://dashboard.ikssa.io/
echo "✅ อัปเดตหน้าเว็บแล้ว — กด Ctrl+Shift+R ที่เบราว์เซอร์"
