#!/usr/bin/env bash
set -euo pipefail

RG=${RG:-rg-petclinic}
LOC=${LOC:-francecentral}

VNET=${VNET:-vnet-petclinic}
SUB_APP=${SUB_APP:-subnet-app}
ADDR=${ADDR:-10.0.0.0/16}
CIDR_APP=${CIDR_APP:-10.0.2.0/24}

NSG_APP=${NSG_APP:-nsg-app}
NIC_BACK=${NIC_BACK:-nic-back}
NIC_DB=${NIC_DB:-nic-db}
VM_WEB="${VM_WEB:-vm-web}"
VM_BACK=${VM_BACK:-vm-backend}
VM_DB=${VM_DB:-vm-db}
VM_ALL=${VM_ALL:-vm-all}
SIZE=${SIZE:-Standard_B1ms}
ADMIN=${ADMIN:-azureuser}

FRONT_PORT=${FRONT_PORT:-80}
BACK_PORT=${BACK_PORT:-8080}
DB_PORT=${DB_PORT:-3306}


vm_exists() { az vm show --resource-group "$RG" --name "$1" --query "name" -o tsv >/dev/null 2>&1; }

if vm_exists "$VM_ALL"; then
  VM_WEB="$VM_ALL"
  VM_BACK="$VM_ALL"
  VM_DB="$VM_ALL"
  DB_IP="127.0.0.1"
  BACK_IP="127.0.0.1"
else
  DB_IP=${DB_IP:-$(az vm list-ip-addresses --resource-group "$RG" --name "$VM_DB" \
    --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv)}
  BACK_IP=${BACK_IP:-$(az vm list-ip-addresses --resource-group "$RG" --name "$VM_BACK" \
    --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv)}
fi

# DB instalation and configuration
az vm run-command invoke --resource-group "$RG" --name "$VM_DB" --command-id RunShellScript --scripts "
set -eux

sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-server

if [[ \"$VM_DB\" == \"$VM_BACK\" && \"$VM_BACK\" == \"$VM_WEB\" ]]; then
  sudo sed -i 's/^bind-address.*/bind-address = 127.0.0.1/' /etc/mysql/mysql.conf.d/mysqld.cnf || true
else
  sudo sed -i 's/^bind-address.*/bind-address = 0.0.0.0/' /etc/mysql/mysql.conf.d/mysqld.cnf || true
fi



sudo systemctl enable mysql
sudo systemctl restart mysql

sudo mysql -e \"DROP DATABASE IF EXISTS petclinic;\"
sudo mysql -e \"CREATE DATABASE petclinic CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;\"
sudo mysql -e \"CREATE USER IF NOT EXISTS 'petuser'@'%' IDENTIFIED BY 'petpass';\"
sudo mysql -e \"GRANT ALL PRIVILEGES ON petclinic.* TO 'petuser'@'%'; FLUSH PRIVILEGES;\"

" >/dev/null


# Backend configurations
az vm run-command invoke --resource-group "$RG" --name "$VM_BACK" --command-id RunShellScript --scripts "
set -eux
sudo apt-get update -y
sudo apt-get install -y openjdk-17-jdk git curl unzip

cd /opt
sudo rm -rf spring-petclinic-rest
sudo git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
cd spring-petclinic-rest

# Maven
sudo chmod +x mvnw
sudo ./mvnw -q -DskipTests clean package

# move jar file to correct folder
sudo mkdir -p /opt/petclinic
sudo cp target/spring-petclinic-rest-*.jar /opt/petclinic/petclinic.jar

# Setup DB conetion and connect to DB
sudo tee /etc/petclinic-backend.env > /dev/null <<EOF
SPRING_PROFILES_ACTIVE=mysql,spring-data-jpa
SPRING_DATASOURCE_URL=jdbc:mysql://$DB_IP:${DB_PORT}/petclinic?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC
SPRING_DATASOURCE_USERNAME=petuser
SPRING_DATASOURCE_PASSWORD=petpass
SERVER_PORT=${BACK_PORT}
SPRING_DATASOURCE_DRIVER_CLASS_NAME=com.mysql.cj.jdbc.Driver
SPRING_JPA_HIBERNATE_DDL_AUTO=none
SPRING_JPA_OPEN_IN_VIEW=false
EOF


# Unit systemd
sudo tee /etc/systemd/system/petclinic-backend.service > /dev/null <<'UNIT'

[Unit]
Description=Spring Petclinic REST (MySQL)
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-backend.env
WorkingDirectory=/opt/petclinic
ExecStart=/usr/bin/java -jar /opt/petclinic/petclinic.jar \
  --spring.profiles.active=\${SPRING_PROFILES_ACTIVE} \
  --spring.datasource.url=\${SPRING_DATASOURCE_URL} \
  --spring.datasource.username=\${SPRING_DATASOURCE_USERNAME} \
  --spring.datasource.password=\${SPRING_DATASOURCE_PASSWORD} \
  --server.port=\${SERVER_PORT}
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable --now petclinic-backend

#Wait until Tomcat start working
for i in {1..12}; do
  if ss -ltn | grep -q ":${BACK_PORT}\b"; then break; fi
  sleep 5
done

" >/dev/null

#Frontend configurations
FRONTEND_PAYLOAD=$(cat <<'EOS'
#!/usr/bin/env bash
set -eux

BACK_IP="$1"
FRONT_PORT="$2"
BACK_PORT="$3"
export BACK_IP FRONT_PORT BACK_PORT

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y curl git build-essential
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs
fi

cd /opt
rm -rf spring-petclinic-angular
git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
cd spring-petclinic-angular

sed -i "s#apiBaseUrl:.*#apiBaseUrl: '/petclinic/api/',#" src/environments/environment.ts || true
sed -i "s#apiBaseUrl:.*#apiBaseUrl: '/petclinic/api/',#" src/environments/environment.prod.ts || true

npm ci
npm run build

# Copy build (sh-compatible)
rm -rf /var/www/petclinic
mkdir -p /var/www/petclinic
DIST_INDEX="$(ls -1 dist/*/browser/index.html 2>/dev/null | head -n1)"
if [ -n "$DIST_INDEX" ]; then
  SRC_DIR="$(dirname "$DIST_INDEX")"
elif [ -n "$(ls -1 dist/*/index.html 2>/dev/null | head -n1)" ]; then
  SRC_DIR="$(dirname "$(ls -1 dist/*/index.html 2>/dev/null | head -n1)")"
else
  SRC_DIR="dist"
fi
cp -r "$SRC_DIR"/* /var/www/petclinic/

if [ -f /var/www/petclinic/index.html ]; then
  sed -i 's#<base href="[^"]*"#<base href="/"#' /var/www/petclinic/index.html
fi

systemctl stop petclinic-web || true
systemctl disable petclinic-web || true
pkill -f '[n]ode /opt/petclinic-proxy/server.js' || true
sleep 1

mkdir -p /opt/petclinic-proxy
cd /opt/petclinic-proxy
[ -f package.json ] || npm init -y
npm i express http-proxy-middleware@^2 --omit=dev

cat >/opt/petclinic-proxy/server.js <<'EOFJS'
const express = require('express');
const { createProxyMiddleware } = require('http-proxy-middleware');

const app = express();
const BACK = process.env.BACK_IP;
const PORT = Number(process.env.FRONT_PORT || 80);
const BACKEND_PORT = Number(process.env.BACKEND_PORT || 8080);

if (!BACK) {
  console.error('BACK_IP env is missing');
  process.exit(1);
}

app.use(express.static('/var/www/petclinic'));

app.use('/petclinic/api', createProxyMiddleware({
  target: 'http://' + BACK + ':' + BACKEND_PORT,
  changeOrigin: true,
  logLevel: 'silent'
}));


app.get(/^\/(?!petclinic\/api|healthz).*/, (_req, res) => {
  res.sendFile('/var/www/petclinic/index.html');
});

app.get('/healthz', (_req, res) => res.json({ ok: true }));

app.listen(PORT, '0.0.0.0', () => {
  console.log('petclinic-web listening on :' + PORT + ', proxy -> ' + BACK + ':' + BACKEND_PORT);
});
EOFJS

cat >/etc/petclinic-web.env <<EOFENV
BACK_IP='$BACK_IP'
FRONT_PORT='$FRONT_PORT'
BACKEND_PORT='$BACK_PORT'
EOFENV


cat >/etc/systemd/system/petclinic-web.service <<'EOFUNIT'
[Unit]
Description=Petclinic Frontend (Express static + proxy)
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-web.env
WorkingDirectory=/opt/petclinic-proxy
ExecStart=/usr/bin/node /opt/petclinic-proxy/server.js
Restart=always
RestartSec=2
User=root

[Install]
WantedBy=multi-user.target
EOFUNIT

systemctl daemon-reload
systemctl enable --now petclinic-web
sleep 3
EOS
)

az vm run-command invoke --resource-group "$RG" --name "$VM_WEB" --command-id RunShellScript --scripts "$FRONTEND_PAYLOAD" --parameters "$BACK_IP" "$FRONT_PORT" "$BACK_PORT" >/dev/null



WEB_IP="$(az vm list-ip-addresses -g "$RG" -n "$VM_WEB" --query "[0].virtualMachine.network.publicIpAddresses[0].ipAddress" -o tsv || true)"
echo "Frontend:           http://${WEB_IP}/"