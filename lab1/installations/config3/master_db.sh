set -eux

DB_NAME="$1"
DB_USER="$2"
DB_PASS="$3"


[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"

apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-server

cat >/etc/mysql/mysql.conf.d/mysqld.cnf <<'CONF'
[mysqld]
bind-address = 0.0.0.0
server-id = 1
log_bin = /var/log/mysql/mysql-bin.log
binlog_do_db = petclinic
CONF

systemctl enable mysql
systemctl restart mysql

mysql -uroot -e "
CREATE DATABASE IF NOT EXISTS ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'%' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'%';
CREATE USER IF NOT EXISTS 'repl'@'%' IDENTIFIED WITH mysql_native_password BY 'replpass';
GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';
FLUSH PRIVILEGES;
"

mysql -uroot -e 'SHOW MASTER STATUS;'