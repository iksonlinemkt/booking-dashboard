#!/bin/bash
# Deploy BK&RS dashboard to Hostinger VPS (Apache): https://dashboard.ikssa.io
# Safe to re-run. Does not touch other vhosts (api, stock, n8n, chat, company site).
set -euo pipefail
DOM=dashboard.ikssa.io
WEB=/var/www/iks-dashboard-web
SRC="$(cd "$(dirname "$0")" && pwd)"
CONF=/etc/apache2/sites-available/$DOM.conf

echo "== 0/7 ตรวจว่า Apache เป็นตัวรับพอร์ต 80/443"
if ! ss -tlnp | grep -E ':443 ' | grep -q apache2; then
  echo "❌ พอร์ต 443 ไม่ได้ถูกถือโดย apache2 — หยุดเพื่อความปลอดภัย (ส่งผล: ss -tlnp | grep -E ':80 |:443 ' มาให้ผมดู)"
  exit 1
fi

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

echo "== 3/7 sync.php (เพิ่มโดเมนใหม่)"
if cmp -s "$SRC/sync.php" /var/www/iksdashboard/sync.php; then
  echo "เป็นเวอร์ชันใหม่อยู่แล้ว ข้าม"
else
  cp -a /var/www/iksdashboard/sync.php "/var/www/iksdashboard/sync.php.bak-$(date +%F_%H%M)"
  cp "$SRC/sync.php" /var/www/iksdashboard/sync.php
  chown www-data:www-data /var/www/iksdashboard/sync.php
fi
php -l /var/www/iksdashboard/sync.php

echo "== 4/7 ล้างไฟล์ nginx ที่สคริปต์รุ่นก่อนสร้างไว้ (ถ้ามี) แล้วตั้ง Apache พอร์ต 80 เพื่อขอใบรับรอง"
rm -f /etc/nginx/sites-enabled/$DOM /etc/nginx/sites-available/$DOM
a2enmod headers >/dev/null 2>&1 || true
if [ ! -d "/etc/letsencrypt/live/$DOM" ]; then
cat > "$CONF" <<VH80
<VirtualHost *:80>
    ServerName $DOM
    DocumentRoot $WEB
    <Directory $WEB>
        Options -Indexes
        AllowOverride None
        Require all granted
    </Directory>
</VirtualHost>
VH80
a2ensite "$DOM" >/dev/null
if ! apache2ctl configtest; then a2dissite "$DOM" >/dev/null; echo "❌ ตั้งค่า Apache ไม่ผ่าน — ยกเลิกแล้ว ไม่กระทบเว็บอื่น"; exit 1; fi
systemctl reload apache2
echo "== 5/7 ขอใบรับรอง SSL"
certbot certonly --webroot -w "$WEB" -d "$DOM" --non-interactive --agree-tos
else
echo "== 5/7 มีใบรับรองอยู่แล้ว ข้าม"
fi

echo "== 6/7 Apache ตัวจริง: 80 -> 443"
cp -a "$CONF" "$CONF.bak-$(date +%F_%H%M)" 2>/dev/null || true
cat > "$CONF" <<VHFINAL
<VirtualHost *:80>
    ServerName $DOM
    Redirect permanent / https://$DOM/
</VirtualHost>

<IfModule mod_ssl.c>
<VirtualHost *:443>
    ServerName $DOM
    DocumentRoot $WEB

    <Directory $WEB>
        Options -Indexes
        AllowOverride None
        Require all granted
        DirectoryIndex index.html
    </Directory>

    # หน้าเว็บ: ไม่แคช เพื่อให้แก้แล้วเห็นผลทันที
    <Files "index.html">
        Header set Cache-Control "no-cache"
    </Files>
    # ไลบรารี: ชื่อไฟล์มีเลขเวอร์ชัน แคชได้นาน
    <Directory $WEB/libs>
        Header set Cache-Control "public, max-age=2592000, immutable"
    </Directory>

    SSLCertificateFile /etc/letsencrypt/live/$DOM/fullchain.pem
    SSLCertificateKeyFile /etc/letsencrypt/live/$DOM/privkey.pem
    Include /etc/letsencrypt/options-ssl-apache.conf
</VirtualHost>
</IfModule>
VHFINAL
a2ensite "$DOM" >/dev/null
apache2ctl configtest
systemctl reload apache2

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
curl -sk -o /dev/null -w "stock           HTTP %{http_code}\n" "https://stock.ikssa.io/"
echo -n "CORS sync.php   : "
curl -s -i -X OPTIONS -H "Origin: https://$DOM" https://api.ikssa.io/sync.php | grep -i '^access-control-allow-origin' || echo "ไม่พบ header (ผิดปกติ)"
echo
echo "✅ เสร็จ — เปิด https://$DOM ในเบราว์เซอร์ได้เลย"
