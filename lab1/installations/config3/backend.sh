set -eux

DB_IP="$1"
DB_PORT="$2"
DB_NAME="$3"
DB_USER="$4"
DB_PASS="$5"
BACK_PORT="$6"

[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"
apt-get update -y
DEBIAN_FRONTEND=noninteractive
apt-get install -y openjdk-17-jdk git curl unzip mysql-client ca-certificates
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
SPRING_DATASOURCE_URL=jdbc:mysql://${DB_IP}:${DB_PORT}/${DB_NAME}?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC
SPRING_DATASOURCE_USERNAME=${DB_USER}
SPRING_DATASOURCE_PASSWORD=${DB_PASS}
SERVER_PORT=${BACK_PORT}
EOF

cat >/usr/local/bin/petclinic-db-prepare.sh <<'SH'
#!/usr/bin/env bash
set -euo pipefail
DB_HOST=${1:-127.0.0.1}
DB_NAME="{{DB_NAME}}"
DB_USER="{{DB_USER}}"
DB_PASS="{{DB_PASS}}"
mysql -h "$DB_HOST" -u"$DB_USER" -p"$DB_PASS" "$DB_NAME" < /opt/spring-petclinic-rest/src/main/resources/db/mysql/schema.sql
if [ -f /opt/spring-petclinic-rest/src/main/resources/db/mysql/data.sql ]; then
  mysql -h "$DB_HOST" -u"$DB_USER" -p"$DB_PASS" "$DB_NAME" < /opt/spring-petclinic-rest/src/main/resources/db/mysql/data.sql
fi
SH

sed -i "s/{{DB_NAME}}/${DB_NAME}/g; s/{{DB_USER}}/${DB_USER}/g; s/{{DB_PASS}}/${DB_PASS}/g" /usr/local/bin/petclinic-db-prepare.sh

chmod +x /usr/local/bin/petclinic-db-prepare.sh

cat >/etc/systemd/system/petclinic-backend.service <<UNIT
[Unit]
Description=Spring Petclinic REST
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-backend.env
WorkingDirectory=/opt/petclinic
ExecStartPre=/usr/local/bin/petclinic-db-prepare.sh ${DB_IP}
ExecStart=/usr/bin/java -jar /opt/petclinic/petclinic.jar
Restart=always
RestartSec=8

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now petclinic-backend
sleep 6
curl -fsS --max-time 5 "http://${LOOPBACK}:${BACK_PORT}/actuator/health" || true