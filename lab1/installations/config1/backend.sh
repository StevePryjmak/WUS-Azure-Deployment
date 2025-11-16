#!/usr/bin/env bash
set -euxo pipefail
DB_HOST="$1"
PORT_DATABASE="$2"
DB_DATABASE="$3"
DB_USERNAME="$4"
DB_PASSWORD="$5"
PORT_BACKEND="$6"
LOOPBACK="${7:-127.0.0.1}"

[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"

# Update package lists
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y --no-install-recommends openjdk-17-jdk git curl unzip mysql-client ca-certificates procps
apt-get clean
rm -rf /var/lib/apt/lists/*

# clone and build the source code
cd /opt
rm -rf spring-petclinic-rest
git clone --depth 1 https://github.com/spring-petclinic/spring-petclinic-rest.git spring-petclinic-rest
cd spring-petclinic-rest
chmod +x mvnw
./mvnw -q -DskipTests clean package

mkdir -p /opt/petclinic

JAR_PATH="$(ls -1 target/*.jar | grep -E 'petclinic.*\.jar$' | head -n1)"
[ -n "$JAR_PATH" ] || { echo "Jar not found in target/"; exit 1; }
cp "$JAR_PATH" /opt/petclinic/petclinic.jar

# backend config
cat >/etc/petclinic-backend.env <<EOF
SPRING_PROFILES_ACTIVE=mysql,spring-data-jpa
SPRING_DATASOURCE_URL=jdbc:mysql://${DB_HOST}:${PORT_DATABASE}/${DB_DATABASE}?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC
SPRING_DATASOURCE_USERNAME=${DB_USERNAME}
SPRING_DATASOURCE_PASSWORD=${DB_PASSWORD}
SERVER_PORT=${PORT_BACKEND}
EOF

# set up the database schema and insert data
cat >/usr/local/bin/petclinic-db-prepare.sh <<'SH'
#!/usr/bin/env bash
set -euo pipefail
DB_HOST=${1:-127.0.0.1}
DB_DATABASE="{{DB_DATABASE}}"
DB_USERNAME="{{DB_USERNAME}}"
DB_PASSWORD="{{DB_PASSWORD}}"
mysql -h "$DB_HOST" -u"$DB_USERNAME" -p"$DB_PASSWORD" "$DB_DATABASE" < /opt/spring-petclinic-rest/src/main/resources/db/mysql/schema.sql
if [ -f /opt/spring-petclinic-rest/src/main/resources/db/mysql/data.sql ]; then
  mysql -h "$DB_HOST" -u"$DB_USERNAME" -p"$DB_PASSWORD" "$DB_DATABASE" < /opt/spring-petclinic-rest/src/main/resources/db/mysql/data.sql
fi
SH

sed -i "s/{{DB_DATABASE}}/${DB_DATABASE}/g; s/{{DB_USERNAME}}/${DB_USERNAME}/g; s/{{DB_PASSWORD}}/${DB_PASSWORD}/g" /usr/local/bin/petclinic-db-prepare.sh
chmod +x /usr/local/bin/petclinic-db-prepare.sh

# сreate systemd service for backend
cat >/etc/systemd/system/petclinic-backend.service <<UNIT
[Unit]
Description=Backend
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/petclinic-backend.env
WorkingDirectory=/opt/petclinic
ExecStartPre=/usr/local/bin/petclinic-db-prepare.sh ${DB_HOST}
ExecStart=/usr/bin/java -jar /opt/petclinic/petclinic.jar
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now petclinic-backend
sleep 5
curl -fsS --max-time 5 "http://${LOOPBACK}:${PORT_BACKEND}/actuator/health" || true
