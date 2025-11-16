set -eux

DB_IP="$1"

[ "$(id -u)" -eq 0 ] || exec sudo bash "$0" "$@"

apt-get update -y
DEBIAN_FRONTEND=noninteractive
apt-get install -y mysql-server

cat >/etc/mysql/mysql.conf.d/mysqld.cnf <<'CONF'
[mysqld]
bind-address = 0.0.0.0
server-id = 2
relay-log = /var/log/mysql/mysql-relay-bin.log
read_only = 1
CONF

systemctl enable mysql
systemctl restart mysql
sleep 10

mysql -uroot -e "
STOP SLAVE;
CHANGE MASTER TO
  MASTER_HOST='${DB_IP}',
  MASTER_USER='repl',
  MASTER_PASSWORD='replpass',
  MASTER_LOG_FILE='mysql-bin.000001',
  MASTER_LOG_POS=4;
START SLAVE;
SHOW SLAVE STATUS\G;
"