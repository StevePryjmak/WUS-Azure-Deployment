#!/usr/bin/env bash
set -euo pipefail

MODE=${MODE:-triple}                     # triple | single
RG=${RG:-rg-petclinic}
LOC=${LOC:-francecentral}
VNET=${VNET:-vnet-petclinic}
SUB_APP=${SUB_APP:-subnet-app}
ADDR=${ADDR:-10.0.0.0/16}
CIDR_APP=${CIDR_APP:-10.0.2.0/24}

VM_WEB=${VM_WEB:-vm-web}
VM_BACK=${VM_BACK:-vm-backend}
VM_DB=${VM_DB:-vm-db}
SIZE=${SIZE:-Standard_B1ms}
ADMIN=${ADMIN:-azureuser}

FRONT_PORT=${FRONT_PORT:-80}
BACK_PORT=${BACK_PORT:-8080}
DB_PORT=${DB_PORT:-3306}

DB_USER=${DB_USER:-petuser}
DB_PASS=${DB_PASS:-petpass}
DB_NAME=${DB_NAME:-petclinic}


DB_IP_OVERRIDE=${DB_IP_OVERRIDE:-}
BACK_IP_OVERRIDE=${BACK_IP_OVERRIDE:-}
LOOPBACK=${LOOPBACK:-127.0.0.1}


say(){ echo -e "$*"; }
ensure_rg(){ az group create -l "$LOC" -n "$RG" -o none; }
ensure_net(){
  az network vnet show -g "$RG" -n "$VNET" >/dev/null 2>&1 || \
  az network vnet create -g "$RG" -n "$VNET" --address-prefixes "$ADDR" \
    --subnet-name "$SUB_APP" --subnet-prefixes "$CIDR_APP" -o none
}
ensure_vm(){
  local name="$1"; local nsg="$2"
  az vm show -g "$RG" -n "$name" >/dev/null 2>&1 && return 0
  az network nsg create -g "$RG" -n "$nsg" -o none
  az vm create -g "$RG" -n "$name" --image Ubuntu2204 --size "$SIZE" \
    --admin-username "$ADMIN" --generate-ssh-keys \
    --vnet-name "$VNET" --subnet "$SUB_APP" --nsg "$nsg" -o none
}

az_nsg_rule_ensure() {
  local nsg="$1" name="$2" priority="$3" ports="$4"
  if az network nsg rule show -g "$RG" --nsg-name "$nsg" -n "$name" >/dev/null 2>&1; then
    az network nsg rule update -g "$RG" --nsg-name "$nsg" -n "$name" \
      --priority "$priority" --access Allow --protocol Tcp --direction Inbound \
      --source-address-prefixes Internet --destination-port-ranges $ports -o none
  else
    az network nsg rule create -g "$RG" --nsg-name "$nsg" -n "$name" \
      --priority "$priority" --access Allow --protocol Tcp --direction Inbound \
      --source-address-prefixes Internet --destination-port-ranges $ports -o none
  fi
}
open_ports() {
  local nsg="$1" http_port="$2"
  az_nsg_rule_ensure "$nsg" allow-ssh 100 22
  if [[ "$http_port" != "none" ]]; then
    az_nsg_rule_ensure "$nsg" allow-http 110 "$http_port"
  fi
}

vm_id(){   az vm show -g "$RG" -n "$1" --query id -o tsv; }
vm_priv(){ az vm list-ip-addresses -g "$RG" -n "$1" --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv; }
vm_pub(){  az vm list-ip-addresses -g "$RG" -n "$1" --query "[0].virtualMachine.network.publicIpAddresses[0].ipAddress" -o tsv; }

run(){ az vm run-command invoke --ids "$1" --command-id RunShellScript --scripts "$2" -o none; }


ensure_rg
ensure_net

if [[ "$MODE" == "single" ]]; then
  VM_ALL=${VM_ALL:-vm-all}
  ensure_vm "$VM_ALL" nsg-all
  open_ports nsg-all "$FRONT_PORT"
  VM_WEB="$VM_ALL"; VM_BACK="$VM_ALL"; VM_DB="$VM_ALL"
else
  ensure_vm "$VM_WEB" nsg-web
  ensure_vm "$VM_BACK" nsg-back
  ensure_vm "$VM_DB"  nsg-db
  open_ports nsg-web "$FRONT_PORT"
fi

VM_WEB_ID=$(vm_id "$VM_WEB"); VM_BACK_ID=$(vm_id "$VM_BACK"); VM_DB_ID=$(vm_id "$VM_DB")


DB_IP=${DB_IP_OVERRIDE:-$(vm_priv "$VM_DB")}
BACK_IP=${BACK_IP_OVERRIDE:-$(vm_priv "$VM_BACK")}
WEB_IP=$(vm_pub "$VM_WEB")

[[ -n "$DB_IP" && -n "$BACK_IP" ]] || { exit 1; }

#  MySQL on VM_DB
run "$VM_DB_ID" "
set -eux
[ \$(id -u) -eq 0 ] || exec sudo bash \"\$0\" \"\$@\"
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-server
# nasłuch na wszystkich interfejsach (dla 3-VM)
grep -q '^bind-address' /etc/mysql/mysql.conf.d/mysqld.cnf && \
  sed -i 's/^bind-address.*/bind-address = 0.0.0.0/' /etc/mysql/mysql.conf.d/mysqld.cnf || \
  echo 'bind-address = 0.0.0.0' >> /etc/mysql/mysql.conf.d/mysqld.cnf
systemctl enable mysql
systemctl restart mysql
mysql -uroot -e \"
CREATE DATABASE IF NOT EXISTS $DB_NAME CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '$DB_USER'@'%' IDENTIFIED BY '$DB_PASS';
GRANT ALL PRIVILEGES ON $DB_NAME.* TO '$DB_USER'@'%'; FLUSH PRIVILEGES; \"
ss -ltnp | grep ':$DB_PORT' >/dev/null
"

# Backend (REST) on VM_BACK

run "$VM_BACK_ID" "
set -eux
[ \$(id -u) -eq 0 ] || exec sudo bash \"\$0\" \"\$@\"
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y openjdk-17-jdk git curl unzip mysql-client ca-certificates
cd /opt
rm -rf spring-petclinic-rest
git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
cd spring-petclinic-rest
chmod +x mvnw
./mvnw -q -DskipTests clean package
mkdir -p /opt/petclinic
cp target/spring-petclinic-rest-*.jar /opt/petclinic/petclinic.jar


cat >/etc/petclinic-backend.env <<EOF
SPRING_PROFILES_ACTIVE=mysql,spring-data-jpa
SPRING_DATASOURCE_URL=jdbc:mysql://$DB_IP:$DB_PORT/$DB_NAME?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC
SPRING_DATASOURCE_USERNAME=$DB_USER
SPRING_DATASOURCE_PASSWORD=$DB_PASS
SERVER_PORT=$BACK_PORT
EOF

# przygotowanie schematu – host DB przekazywany jako parametr (bez twardego wpisu)
cat >/usr/local/bin/petclinic-db-prepare.sh <<'SH'
#!/usr/bin/env bash
set -euo pipefail
DB_HOST=\${1:-127.0.0.1}
DB_NAME='"$DB_NAME"'
DB_USER='"$DB_USER"'
DB_PASS='"$DB_PASS"'
mysql -h "\$DB_HOST" -u"\$DB_USER" -p"\$DB_PASS" "\$DB_NAME" < /opt/spring-petclinic-rest/src/main/resources/db/mysql/schema.sql
if [ -f /opt/spring-petclinic-rest/src/main/resources/db/mysql/data.sql ]; then
  mysql -h "\$DB_HOST" -u"\$DB_USER" -p"\$DB_PASS" "\$DB_NAME" < /opt/spring-petclinic-rest/src/main/resources/db/mysql/data.sql
fi
SH
chmod +x /usr/local/bin/petclinic-db-prepare.sh

# jednostka systemd – DB host podstawiany z wartości zmiennej, nie na stałe
cat >/etc/systemd/system/petclinic-backend.service <<UNIT
[Unit]
Description=Spring Petclinic REST
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-backend.env
WorkingDirectory=/opt/petclinic
ExecStartPre=/usr/local/bin/petclinic-db-prepare.sh $DB_IP
ExecStart=/usr/bin/java -jar /opt/petclinic/petclinic.jar
Restart=always
RestartSec=8

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now petclinic-backend
sleep 6
curl -fsS --max-time 5 http://$LOOPBACK:$BACK_PORT/actuator/health || true
"

#Frontend + proxy on VM_WEB
run "$VM_WEB_ID" "
set -eux
[ \$(id -u) -eq 0 ] || exec sudo bash \"\$0\" \"\$@\"
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y curl git build-essential ca-certificates
command -v node >/dev/null 2>&1 || { curl -fsSL https://deb.nodesource.com/setup_20.x | bash -; DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs; }

cd /opt
rm -rf spring-petclinic-angular
git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
cd spring-petclinic-angular


sed -i \"s#http://localhost:9966/petclinic/api/#/petclinic/api/#g\" \$(grep -RIl 'localhost:9966' src || true) || true
sed -i \"s#apiBaseUrl:.*#apiBaseUrl: '/petclinic/api/',#\" src/environments/environment.ts || true
sed -i \"s#apiBaseUrl:.*#apiBaseUrl: '/petclinic/api/',#\" src/environments/environment.prod.ts || true

npm ci
npx ng build --configuration production

# kopia builda – wykrywamy rzeczywisty katalog dist bez „sztywnego” wzorca
rm -rf /var/www/petclinic
mkdir -p /var/www/petclinic
DIST_INDEX=\$(find dist -type f -name index.html | head -n1 || true)
[ -n \"\$DIST_INDEX\" ] || { echo 'No index.html in dist'; exit 1; }
cp -a \$(dirname \"\$DIST_INDEX\")/* /var/www/petclinic/


mkdir -p /opt/petclinic-proxy
cd /opt/petclinic-proxy
npm init -y -q
npm i express http-proxy-middleware@^2 --omit=dev

cat >server.js <<'EOFJS'
const express = require('express');
const { createProxyMiddleware } = require('http-proxy-middleware');
const app = express();
const BACK = process.env.BACK_IP;
const PORT = Number(process.env.FRONT_PORT || 80);
const BACKEND_PORT = Number(process.env.BACKEND_PORT || 8080);
if (!BACK) { console.error('BACK_IP env is missing'); process.exit(1); }
app.use(express.static('/var/www/petclinic'));
app.use('/petclinic/api', createProxyMiddleware({
  target: 'http://' + BACK + ':' + BACKEND_PORT,
  changeOrigin: true, logLevel: 'silent'
}));
app.get(/^\\/(?!petclinic\\/api|healthz).*/, (_req, res) => res.sendFile('/var/www/petclinic/index.html'));
app.get('/healthz', (_req, res) => res.json({ ok: true }));
app.listen(PORT, '0.0.0.0', () => console.log('petclinic-web :' + PORT + ' → ' + BACK + ':' + BACKEND_PORT));
EOFJS


cat >/etc/petclinic-web.env <<EOFENV
BACK_IP='$BACK_IP'
FRONT_PORT='$FRONT_PORT'
BACKEND_PORT='$BACK_PORT'
EOFENV

cat >/etc/systemd/system/petclinic-web.service <<'UNIT'
[Unit]
Description=Petclinic Frontend (Node proxy)
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-web.env
WorkingDirectory=/opt/petclinic-proxy
ExecStart=/usr/bin/node /opt/petclinic-proxy/server.js
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now petclinic-web
sleep 3
curl -fsS --max-time 5 "http://$LOOPBACK:${FRONT_PORT}/healthz" || true
"


run "$VM_BACK_ID" "curl -fsS http://$LOOPBACK:$BACK_PORT/actuator/health && echo BACKEND_OK || echo BACKEND_FAIL"
run "$VM_WEB_ID"  "curl -fsS http://$LOOPBACK:${FRONT_PORT}/healthz && echo WEB_OK || echo WEB_FAIL"
run "$VM_WEB_ID"  "curl -fsS http://$LOOPBACK:${FRONT_PORT}/petclinic/api/owners | head -c 200 || true"

if [ "$FRONT_PORT" = "80" ]; then
  echo "Open: http://$WEB_IP/"
else
  echo "Open: http://$WEB_IP:$FRONT_PORT/"
fi