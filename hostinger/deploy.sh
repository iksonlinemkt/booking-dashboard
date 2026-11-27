#!/bin/bash
# Deploy BK&RS dashboard to Hostinger VPS: https://dashboard.ikssa.io
set -euo pipefail
DOM=dashboard.ikssa.io
WEB=/var/www/iks-dashboard-web
SRC="$(cd "$(dirname "$0")" && pwd)"
NGX=/etc/nginx/sites-available/$DOM

echo "== 1/7 ตรวจ DNS"
IP=$(getent hosts "$DOM" | awk '{print $1}' | head -1 || true)
if [ "$IP" != "187.127.108.153" ]; then
  echo "❌ DNS ของ $DOM ยังไม่ชี้ไป 187.127.108.153 (ได้: ${IP:-ไม่มี}) — เพิ่ม A record ใน hPanel แล้วรอ 2-5 นาที จากนั้นรันใหม่"
  exit 1
fi

echo "== 2/7 วางไฟล์หน้าเว็บ + ไลบรารี"
mkdir -p "$WEB"
cp -a "$SRC/site/." "$WEB/"
chown -R www-data:www-data "$WEB"
find "$WEB" -type d -exec chmod 755 {} \; ; find "$WEB" -type f -exec chmod 644 {} \;

echo "== 3/7 อัปเดต sync.php (เพิ่มโดเมนใหม่) — สำรองของเดิมไว้ก่อน"
cp -a /var/www/iksdashboard/sync.php "/var/www/iksdashboard/sync.php.bak-$(date +%F_%H%M)"
cp "$SRC/sync.php" /var/www/iksdashboard/sync.php
chown www-data:www-data /var/www/iksdashboard/sync.php
php -l /var/www/iksdashboard/sync.php

echo "== 4/7 nginx (พอร์ต 80 ชั่วคราว เพื่อขอใบรับรอง)"
if [ ! -d "/etc/letsencrypt/live/$DOM" ]; then
cat > "$NGX" <<NGX80
server {
    listen 80;
    server_name $DOM;
    root $WEB;
    location / { try_files \$uri =404; }
}
NGX80
ln -sf "$NGX" /etc/nginx/sites-enabled/$DOM
nginx -t
systemctl reload nginx
echo "== 5/7 ขอใบรับรอง SSL"
certbot certonly --webroot -w "$WEB" -d "$DOM" --non-interactive --agree-tos
else
echo "== 5/7 มีใบรับรองอยู่แล้ว ข้าม"
fi

echo "== 6/7 nginx (ตัวจริง: 80 -> 443)"
cat > "$NGX" <<NGXFINAL
server {
    listen 80;
    server_name $DOM;
    location ^~ /.well-known/acme-challenge/ { root $WEB; }
    location / { return 301 https://\$host\$request_uri; }
}

server {
    listen 443 ssl;
    server_name $DOM;

    ssl_certificate     /etc/letsencrypt/live/$DOM/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOM/privkey.pem;
    include /etc/letsencrypt/options-ssl-nginx.conf;

    root $WEB;
    index index.html;
    autoindex off;

    # หน้าเว็บ: ไม่แคช เพื่อให้แก้แล้วเห็นผลทันที
    location = /index.html { add_header Cache-Control "no-cache"; }
    # ไลบรารี: ชื่อไฟล์มีเลขเวอร์ชัน แคชได้นาน
    location /libs/ { add_header Cache-Control "public, max-age=2592000, immutable"; }
    location / { try_files \$uri =404; }
}
NGXFINAL
nginx -t
systemctl reload nginx

echo "== 7/7 เพิ่มโฟลเดอร์หน้าเว็บเข้า backup รายวัน (ถ้ามีสคริปต์ backup)"
if [ -f /root/backup_iks.sh ] && ! grep -q iks-dashboard-web /root/backup_iks.sh; then
  sed -i '/^tar czf/i mkdir -p "$W/web"; cp -a /var/www/iks-dashboard-web/. "$W/web/"' /root/backup_iks.sh
  echo "เพิ่มแล้ว"
fi

echo
echo "-------- ตรวจผล --------"
curl -s -o /dev/null -w "หน้าเว็บ        HTTP %{http_code}\n" "https://$DOM/"
curl -s -o /dev/null -w "ไลบรารี Chart   HTTP %{http_code}\n" "https://$DOM/libs/chart-4.4.1.umd.min.js"
curl -s -o /dev/null -w "API ข้อมูล      HTTP %{http_code}\n" "https://api.ikssa.io/api.php?type=all"
echo -n "CORS sync.php   : "
curl -s -i -X OPTIONS -H "Origin: https://$DOM" https://api.ikssa.io/sync.php | grep -i '^access-control-allow-origin' || echo "ไม่พบ header (ผิดปกติ)"
echo
echo "✅ เสร็จ — เปิด https://$DOM ในเบราว์เซอร์ได้เลย"
