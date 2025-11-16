#!/usr/bin/env bash
set -euxo pipefail

BACK_IP="$1";
PORT_FRONTEND="$2";
PORT_BACKEND="$3";
LOOPBACK="${4:-127.0.0.1}"

[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"

apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y curl git build-essential ca-certificates
command -v node >/dev/null 2>&1 || { curl -fsSL https://deb.nodesource.com/setup_20.x | bash -; DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs; }

cd /opt
rm -rf spring-petclinic-angular
git clone --depth 1  https://github.com/spring-petclinic/spring-petclinic-angular.git
cd spring-petclinic-angular

sed -i "s#http://localhost:9966/petclinic/api/#/petclinic/api/#g" $(grep -RIl 'localhost:9966' src || true) || true
sed -i "s#apiBaseUrl:.*#apiBaseUrl: '/petclinic/api/',#" src/environments/environment.ts || true
sed -i "s#apiBaseUrl:.*#apiBaseUrl: '/petclinic/api/',#" src/environments/environment.prod.ts || true

npm ci
npx ng build --configuration production

# copy frontend files to web server
rm -rf /var/www/petclinic
mkdir -p /var/www/petclinic
DIST_INDEX=$(find dist -type f -name index.html | head -n1 || true)
[ -n "$DIST_INDEX" ] || { echo 'No index.html in dist'; exit 1; }
cp -a "$(dirname "$DIST_INDEX")"/* /var/www/petclinic/

# set up a proxy serve
mkdir -p /opt/petclinic-proxy
cd /opt/petclinic-proxy
npm init -y -q
npm i express http-proxy-middleware@^2 --omit=dev

# server serves the frontend and proxies requests to the backend
cat >server.js <<'EOF'
const express = require('express');
const { createProxyMiddleware } = require('http-proxy-middleware');
const app = express();
const BACK = process.env.BACK_IP;
const PORT = Number(process.env.PORT_FRONTEND || 80);
const BACKEND_PORT = Number(process.env.BACKEND_PORT || 8080);
if (!BACK) { console.error('BACK_IP env is missing'); process.exit(1); }
app.use(express.static('/var/www/petclinic'));
app.use('/petclinic/api', createProxyMiddleware({
  target: 'http://' + BACK + ':' + BACKEND_PORT,
  changeOrigin: true, logLevel: 'silent'
}));
app.get(/^\/(?!petclinic\/api|healthz).*/, (_req, res) => res.sendFile('/var/www/petclinic/index.html'));
app.get('/healthz', (_req, res) => res.json({ ok: true }));
app.listen(PORT, '0.0.0.0', () => console.log('petclinic-web :' + PORT + ' → ' + BACK + ':' + BACKEND_PORT));
EOF

cat >/etc/petclinic-web.env <<EOF
BACK_IP='${BACK_IP}'
PORT_FRONTEND='${PORT_FRONTEND}'
BACKEND_PORT='${PORT_BACKEND}'
EOF

cat >/etc/systemd/system/petclinic-web.service <<'UNIT'
[Unit]
Description=Frontend
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-web.env
WorkingDirectory=/opt/petclinic-proxy
ExecStart=/usr/bin/node /opt/petclinic-proxy/server.js
Restart=always
RestartSec=5
User=root

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now petclinic-web

sleep 5
curl -fsS --max-time 5 "http://${LOOPBACK}:${PORT_FRONTEND}/healthz" || true
