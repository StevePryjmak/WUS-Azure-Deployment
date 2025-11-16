#!/usr/bin/env bash
set -euxo pipefail

PORT_DATABASE="$1"
DB_DATABASE="$2"
DB_USERNAME="$3"
DB_PASSWORD="$4"

[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"

apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-server

CFG=/etc/mysql/mysql.conf.d/mysqld.cnf
grep -q '^bind-address' "$CFG" && sed -i 's/^bind-address.*/bind-address = 0.0.0.0/' "$CFG" || echo 'bind-address = 0.0.0.0' >> "$CFG"

systemctl enable mysql
systemctl restart mysql

mysql -uroot -e "
CREATE DATABASE IF NOT EXISTS ${DB_DATABASE} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USERNAME}'@'%' IDENTIFIED BY '${DB_PASSWORD}';
GRANT ALL PRIVILEGES ON ${DB_DATABASE}.* TO '${DB_USERNAME}'@'%';
FLUSH PRIVILEGES;"
ss -ltnp | grep ":${PORT_DATABASE}" >/dev/null
