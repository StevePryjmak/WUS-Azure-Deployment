#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
INSTALL_DIR="$ROOT/installations"

source "$ROOT/common/functions.sh"
source "$ROOT/common/enviroment.sh"

echo "Configuration $CONFIG"

if [[ $CONFIG == "1" ]]; then
  
  ensure_net() {
      ensure_vnet "$VNET" "$NETWORK_RANGE"
      ensure_subnet "$PUB_SUBNET" "$SUBNET_PRIVATE_RANGE" "$VNET"
  }

  ensure_rg
  ensure_net

  open_ports() {
    local nsg="$1" http_port="$2"
    ensure_nsg "$nsg"
    ensure_nsg_rule "$nsg" allow-ssh 100 "Internet" 22
    if [[ "$http_port" != "none" ]]; then
      ensure_nsg "$nsg"
      ensure_nsg_rule "$nsg" allow-http 110 "Internet" "$http_port"
    fi
  }

  if [[ "$MODE" == "single" ]]; then
    VM_ALL=${VM_ALL:-vm-all}
    ensure_vm "$VM_ALL" $PUB_SUBNET nsg-all true
    open_ports nsg-all "$FRONT_PORT"
    VM_WEB="$VM_ALL"; VM_BACK="$VM_ALL"; VM_DB="$VM_ALL"
  else
    ensure_vm "$VM_WEB" $PUB_SUBNET nsg-web true
    ensure_vm "$VM_BACK" $PUB_SUBNET nsg-back true
    ensure_vm "$VM_DB" $PUB_SUBNET nsg-db true
    open_ports nsg-web "$FRONT_PORT"
  fi

  VM_WEB_ID=$(vm_id "$VM_WEB"); VM_BACK_ID=$(vm_id "$VM_BACK"); VM_DB_ID=$(vm_id "$VM_DB")


  DB_IP=${DB_IP_OVERRIDE:-$(vm_priv "$VM_DB")}
  BACK_IP=${BACK_IP_OVERRIDE:-$(vm_priv "$VM_BACK")}
  WEB_IP=$(vm_pub "$VM_WEB")

  [[ -n "$DB_IP" && -n "$BACK_IP" ]] || { exit 1; }

  #  MySQL on VM_DB
  run_remote_script "$VM_DB_ID" "$INSTALL_DIR/config1/db.sh" \
  "$DB_NAME" "$DB_USER" "$DB_PASS" "$DB_PORT"

  # Backend (REST) on VM_BACK
  run_remote_script "$VM_BACK_ID" "$INSTALL_DIR/config1/backend.sh" \
  "$DB_IP" "$DB_PORT" "$DB_NAME" "$DB_USER" "$DB_PASS" "$BACK_PORT"

  #Frontend + proxy on VM_WEB
  run_remote_script "$VM_WEB_ID" "$INSTALL_DIR/config1/frontend.sh" \
  "$BACK_IP" "$FRONT_PORT" "$BACK_PORT"

  run_remote_script "$VM_BACK_ID" "curl -fsS http://$LOOPBACK:$BACK_PORT/actuator/health && echo BACKEND_OK || echo BACKEND_FAIL" 
  run_remote_script "$VM_WEB_ID"  "curl -fsS http://$LOOPBACK:${FRONT_PORT}/healthz && echo WEB_OK || echo WEB_FAIL"
  run_remote_script "$VM_WEB_ID"  "curl -fsS http://$LOOPBACK:${FRONT_PORT}/petclinic/api/owners | head -c 200 || true"

  if [ "$FRONT_PORT" = "80" ]; then
    echo "Open: http://$WEB_IP/"
  else
    echo "Open: http://$WEB_IP:$FRONT_PORT/"
  fi

elif [[ $CONFIG == "3" ]]; then

  ensure_net() {
      ensure_vnet "$VNET" "$NETWORK_RANGE"
      ensure_subnet "$PUB_SUBNET" "$SUBNET_PRIVATE_RANGE" "$VNET"
  }

  open_http_port() {
    local nsg="$1" http_port="$2"
    if [[ "$http_port" != "none" ]]; then
      ensure_nsg "$nsg"
      ensure_nsg_rule "$nsg" allow-http 110 "Internet" "$http_port" 
    fi
  }

  open_ssh_port() {
    local nsg="$1"
    local source="$2"
    ensure_nsg "$nsg"
    ensure_nsg_rule "$nsg" allow-ssh 100 "$source" 22 
  }

  ensure_rg
  ensure_net

  ensure_vm "$VM_WEB" $PUB_SUBNET nsg-public true
  ensure_vm "$VM_BACK" $PUB_SUBNET nsg-private false
  ensure_vm "$VM_DB" $PUB_SUBNET nsg-private false
  ensure_vm "$VM_DB_SLAVE" $PUB_SUBNET nsg-private false

  open_http_port nsg-public "$FRONT_PORT"
  open_ssh_port nsg-public "Internet"

  VM_WEB_ID=$(vm_id "$VM_WEB")
  VM_BACK_ID=$(vm_id "$VM_BACK") 
  VM_DB_ID=$(vm_id "$VM_DB")
  VM_DB_SLAVE_ID=$(vm_id "$VM_DB_SLAVE")


  DB_IP=${DB_IP_OVERRIDE:-$(vm_priv "$VM_DB")}
  BACK_IP=${BACK_IP_OVERRIDE:-$(vm_priv "$VM_BACK")}
  WEB_IP=$(vm_pub "$VM_WEB")
  DB_IP_SLAVE=$(vm_priv "$VM_DB_SLAVE")

  if [[ -z "$WEB_IP" ]]; then
    echo "Error: No public IP found for VM_WEB ($VM_WEB)"
    exit 1
  fi

  [[ -n "$DB_IP" && -n "$DB_IP_SLAVE" && -n "$BACK_IP" ]] || { 
    echo "Error: Could not get private IPs for all VMs"
    exit 1
  }

  # MASTER: MySQL on VM_DB
  echo "Configuring MySQL MASTER"
  run_remote_script "$VM_DB_ID" "$INSTALL_DIR/config3/master_db.sh"\
  "$DB_NAME" "$DB_USER" "$DB_PASS" 

  # SLAVE: MySQL on VM_DB_SLAVE
  echo "creating DB slave configuration"
  run_remote_script "$VM_DB_SLAVE_ID" "$INSTALL_DIR/config3/slave_db.sh" \
  "$DB_IP"

  # Backend (REST) on VM_BACK
  echo "Creating backend configuration"
  run_remote_script "$VM_BACK_ID" "$INSTALL_DIR/config3/backend.sh" \
  "$DB_IP" "$DB_PORT" "$DB_NAME" "$DB_USER" "$DB_PASS" "$BACK_PORT"

  #Frontend + proxy on VM_WEB
  echo "creating frontend configuration"
  run_remote_script "$VM_WEB_ID" "$INSTALL_DIR/config3/frontend.sh" \
  "$BACK_IP" "$FRONT_PORT" "$BACK_PORT" "$LOOPBACK"

  if [ "$FRONT_PORT" = "80" ]; then
    echo "Open: http://$WEB_IP/"
  else
    echo "Open: http://$WEB_IP:$FRONT_PORT/"
  fi

elif [[ $CONFIG == "4" ]]; then
# VM names
VM_NGINX="vm-nginx"
VM_BACKEND_WRITE="vm-backend-write-and-master" # backend write + master MySQL
VM_BACKEND_READ="vm-backend-read-and-slave"  # backend read + slave MySQL

# Ports
NGINX_HTTP_PORT=80
BACKEND_PORT_WRITE=8080
BACKEND_PORT_READ=8081
MYSQL_PORT_MASTER=3306
MYSQL_PORT_SLAVE=3307   

ensure_rg

ensure_network(){
    ensure_vnet "$VNET" "$NETWORK_RANGE"
    ensure_subnet "$PUB_SUBNET" "$SUBNET_PUBLIC_RANGE" "$VNET"
    ensure_subnet "$PRIV_SUBNET" "$SUBNET_PRIVATE_RANGE" "$VNET"
}
ensure_network

# Create NSGs and rules
ensure_nsg "nsg-public"

ensure_nsg_rule "nsg-public" "AllowHTTP" 1000 "*" 80
ensure_nsg_rule "nsg-public" "AllowSSH" 1001 "*" 22

ensure_nsg "nsg-private"

# VM ensure: always recreate VM (delete if exists, then create)
SSH_KEY_PATH="${HOME}/.ssh/petclinic_key"
SSH_PUB_KEY_PATH="${SSH_KEY_PATH}.pub"

# Ensure SSH key exists
if [ ! -f "$SSH_PUB_KEY_PATH" ]; then
    mkdir -p "${HOME}/.ssh"
    ssh-keygen -t rsa -b 4096 -f "$SSH_KEY_PATH" -N "" >/dev/null
fi

ensure_vm "$VM_NGINX" "$PUB_SUBNET" "nsg-public" true
ensure_vm "$VM_BACKEND_WRITE" "$PRIV_SUBNET" "nsg-private" false
ensure_vm "$VM_BACKEND_READ" "$PRIV_SUBNET" "nsg-private" false

NGINX_PUBLIC_IP=$(az vm show -d -g "$RG" -n "$VM_NGINX" --query publicIps -o tsv)
BACKEND_WRITE_IP=$(az vm show -d -g "$RG" -n "$VM_BACKEND_WRITE" --query privateIps -o tsv)
BACKEND_READ_IP=$(az vm show -d -g "$RG" -n "$VM_BACKEND_READ" --query privateIps -o tsv)

export NGINX_PUBLIC_IP BACKEND_WRITE_IP BACKEND_READ_IP

echo "Public IP of nginx: $NGINX_PUBLIC_IP"
echo "Private IP of backend write: $BACKEND_WRITE_IP"
echo "Private IP of backend read: $BACKEND_READ_IP"

ssh-keygen -R "$NGINX_PUBLIC_IP" || true
VM_NGINX_ID=$(vm_id "$VM_NGINX"); VM_BACKEND_WRITE_ID=$(vm_id "$VM_BACKEND_WRITE"); VM_BACKEND_READ_ID=$(vm_id "$VM_BACKEND_READ")

az_run_cmd_on_vm(){
  local vm_name=${1:?vm required}
  shift
  local script=${*:-}
  az vm run-command invoke -g "$RG" -n "$vm_name" --command-id RunShellScript --scripts "$script" -o none
}

echo "Installing packages on VMs..."
az_run_cmd_on_vm "$VM_NGINX" "sudo apt update && sudo apt install -y curl git npm nginx"
az_run_cmd_on_vm "$VM_BACKEND_WRITE" "sudo apt update && sudo apt install -y openjdk-17-jdk maven mysql-server git"
az_run_cmd_on_vm "$VM_BACKEND_READ" "sudo apt update && sudo apt install -y openjdk-17-jdk maven mysql-server git"
az_run_cmd_on_vm "$VM_NGINX" "sudo systemctl enable nginx"

######################################################
# ON BACKEND_WRITE VM
######################################################

az_run_cmd_on_vm "$VM_BACKEND_WRITE" "sudo tee /etc/mysql/mysql.conf.d/mysqld.cnf > /dev/null <<'EOF'
[mysqld]
# ------------------------------
# BASIC SETTINGS
# ------------------------------
user = mysql
pid-file = /var/run/mysqld/mysqld.pid
socket = /var/run/mysqld/mysqld.sock
port = ${MYSQL_PORT_MASTER}
datadir = /var/lib/mysql

# Listen on all interfaces so the slave can connect
bind-address = 0.0.0.0
mysqlx-bind-address = 127.0.0.1

# ------------------------------
# REPLICATION SETTINGS (MASTER)
# ------------------------------
server-id = 1                   # Unique ID for master
log_bin = /var/log/mysql/mysql-bin.log
binlog_do_db = petclinic        # replicate only the petclinic DB
binlog_format = ROW
max_binlog_size = 100M

# ------------------------------
# OTHER
# ------------------------------
log_error = /var/log/mysql/error.log
EOF
"

az_run_cmd_on_vm "$VM_BACKEND_WRITE" "sudo systemctl restart mysql"
az_run_cmd_on_vm "$VM_BACKEND_WRITE" "sudo systemctl status mysql"



######################################################
# ON BACKEND_READ VM
######################################################

az_run_cmd_on_vm "$VM_BACKEND_READ" "sudo tee /etc/mysql/mysql.conf.d/mysqld.cnf > /dev/null <<'EOF'
[mysqld]
# ------------------------------
# BASIC SETTINGS
# ------------------------------
user = mysql
pid-file = /var/run/mysqld/mysqld.pid
socket = /var/run/mysqld/mysqld.sock
port = ${MYSQL_PORT_SLAVE}
datadir = /var/lib/mysql

# Listen on all interfaces (so apps in private subnet can connect)
bind-address = 0.0.0.0
mysqlx-bind-address = 127.0.0.1

# ------------------------------
# REPLICATION SETTINGS (SLAVE)
# ------------------------------
server-id = 2                  # must be unique (different from master)
relay-log = /var/log/mysql/mysql-relay-bin.log
read_only = 1
log_bin = /var/log/mysql/mysql-bin.log
binlog_do_db = petclinic
binlog_format = ROW

# ------------------------------
# OTHER
# ------------------------------
log_error = /var/log/mysql/error.log
EOF
"

az_run_cmd_on_vm "$VM_BACKEND_READ" "sudo systemctl restart mysql"
az_run_cmd_on_vm "$VM_BACKEND_READ" "sudo systemctl status mysql"


######################################################
# ON BACKEND_WRITE VM
######################################################

# create a temp script with the remote steps, run it and capture the master log file/pos
tmpfile=$(mktemp)
cat > "$tmpfile" <<'REMOTE'
#!/bin/bash
set -euo pipefail

cat > /tmp/master.sql <<'SQL'
DROP USER IF EXISTS 'replica'@'%';
CREATE USER 'replica'@'%' IDENTIFIED WITH mysql_native_password BY 'replica_pass';
GRANT REPLICATION SLAVE ON *.* TO 'replica'@'%';
FLUSH PRIVILEGES;
CREATE DATABASE IF NOT EXISTS petclinic;
SQL

# suppress any output from applying the SQL file
mysql -u root < /tmp/master.sql >/dev/null 2>&1

# print master status as one line: file<tab>pos
mysql -u root -N -e 'SHOW MASTER STATUS' | awk '{print $1 "\t" $2}'
REMOTE

# invoke the script on the VM and capture the raw output
master_status_raw=$(az vm run-command invoke -g "$RG" -n "$VM_BACKEND_WRITE" --command-id RunShellScript --scripts "@$tmpfile" --query "value[0].message" -o tsv)
rm -f "$tmpfile"

# normalize line endings
master_status_raw=$(printf '%s\n' "$master_status_raw" | tr -d '\r')

# Try to extract the mysql-bin line (file and position)
# 1) line that contains "mysql-bin." (most reliable)
master_line=$(printf '%s\n' "$master_status_raw" | awk '/mysql-bin\.[0-9]+/ {print; exit}')

# 2) fallback: first line with two fields and second is numeric
if [ -z "$master_line" ]; then
    master_line=$(printf '%s\n' "$master_status_raw" | awk 'NF>=2 && $2 ~ /^[0-9]+$/ {print; exit}')
fi

# 3) last non-empty line as last resort
if [ -z "$master_line" ]; then
    master_line=$(printf '%s\n' "$master_status_raw" | awk 'NF{line=$0} END{print line}')
fi

# final check
if [ -z "$master_line" ]; then
    echo "Failed to obtain master status from VM output:" >&2
    printf '%s\n' "$master_status_raw" >&2
    exit 1
fi

# split into file and pos (tab or spaces)
MASTER_LOG_FILE=$(awk '{print $1}' <<< "$master_line")
MASTER_LOG_POS=$(awk '{print $2}' <<< "$master_line")

# validate
if ! printf '%s' "$MASTER_LOG_POS" | grep -Eq '^[0-9]+$'; then
    echo "Parsed MASTER_LOG_POS is not numeric: '$MASTER_LOG_POS'" >&2
    echo "Raw output was:" >&2
    printf '%s\n' "$master_status_raw" >&2
    exit 1
fi

export MASTER_LOG_FILE MASTER_LOG_POS

echo "Captured MASTER_LOG_FILE=$MASTER_LOG_FILE"
echo "Captured MASTER_LOG_POS=$MASTER_LOG_POS"


######################################################
# ON BACKEND_READ VM
######################################################

# Configure slave on BACKEND_READ using the captured MASTER_LOG_FILE/MASTER_LOG_POS
az_run_cmd_on_vm "$VM_BACKEND_READ" "sudo tee /tmp/slave.sql > /dev/null <<'EOF'
STOP SLAVE;
CHANGE REPLICATION SOURCE TO
    SOURCE_HOST='$BACKEND_WRITE_IP',
    SOURCE_PORT=${MYSQL_PORT_MASTER},
    SOURCE_USER='replica',
    SOURCE_PASSWORD='replica_pass',
    SOURCE_LOG_FILE='$MASTER_LOG_FILE',
    SOURCE_LOG_POS=$MASTER_LOG_POS;
START SLAVE;
SHOW SLAVE STATUS\G
EOF
sudo mysql -u root < /tmp/slave.sql
sudo rm -f /tmp/slave.sql
"

######################################################
# ON BACKEND_WRITE VM
######################################################

az_run_cmd_on_vm "$VM_BACKEND_WRITE" "sudo tee /tmp/init_petclinic.sql > /dev/null <<'EOF'
CREATE DATABASE IF NOT EXISTS petclinic;
CREATE USER IF NOT EXISTS 'petclinic_user'@'%' IDENTIFIED WITH mysql_native_password BY 'petclinic_pwd';
GRANT ALL PRIVILEGES ON petclinic.* TO 'petclinic_user'@'%';
FLUSH PRIVILEGES;
EOF
sudo mysql -u root < /tmp/init_petclinic.sql
sudo rm -f /tmp/init_petclinic.sql
"

# Deploy backend on BACKEND_WRITE (master, port 8080, MySQL on 3306)
az_run_cmd_on_vm "$VM_BACKEND_WRITE" "bash -lc 'set -euo pipefail
if [ -d spring-petclinic-rest ]; then
    cd spring-petclinic-rest && git pull
else
    git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
    cd spring-petclinic-rest
fi
./mvnw package -DskipTests
nohup java -jar target/*.jar \
    --spring.profiles.active=mysql,spring-data-jpa \
    --server.port=${BACKEND_PORT_WRITE} \
    --spring.datasource.url=jdbc:mysql://localhost:${MYSQL_PORT_MASTER}/petclinic \
    --spring.datasource.username=petclinic_user \
    --spring.datasource.password=petclinic_pwd \
    --spring.datasource.driver-class-name=com.mysql.cj.jdbc.Driver \
    >/dev/null 2>&1 &'"

# ps aux | grep java

# Deploy backend on BACKEND_READ (slave, port 8081, MySQL on 3307)
az_run_cmd_on_vm "$VM_BACKEND_READ" "bash -lc 'set -euo pipefail
if [ -d spring-petclinic-rest ]; then
    cd spring-petclinic-rest && git pull
else
    git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
    cd spring-petclinic-rest
fi
./mvnw package -DskipTests
nohup java -jar target/*.jar \
    --spring.profiles.active=mysql,spring-data-jpa \
    --server.port=${BACKEND_PORT_READ} \
    --spring.datasource.url=jdbc:mysql://localhost:${MYSQL_PORT_SLAVE}/petclinic \
    --spring.datasource.username=petclinic_user \
    --spring.datasource.password=petclinic_pwd \
    --spring.datasource.driver-class-name=com.mysql.cj.jdbc.Driver \
    --spring.sql.init.mode=never \
    --spring.profiles.active=mysql,spring-data-jpa \
    >/dev/null 2>&1 &'"

######################################################
# ON NGINX VM
######################################################

# -------------------------------
# Angular build & deploy script
# -------------------------------

az_run_cmd_on_vm "$VM_NGINX" "git clone https://github.com/spring-petclinic/spring-petclinic-angular.git /home/azureuser/spring-petclinic-angular || true"
az_run_cmd_on_vm "$VM_NGINX" 'bash -s' <<'EOF'
set -euo pipefail
TARGET_DIR=/home/azureuser/spring-petclinic-angular
LOG=/tmp/petclinic_angular_deploy.log

# Log everything
exec > >(tee -a "$LOG") 2>&1
set -x

# Clone or update repo
if [ -d "$TARGET_DIR" ]; then
    cd "$TARGET_DIR"
    git pull || true
else
    mkdir -p /home/azureuser
    git clone https://github.com/spring-petclinic/spring-petclinic-angular.git "$TARGET_DIR"
    cd "$TARGET_DIR"
fi

# Fix ownership
sudo chown -R azureuser:azureuser "$TARGET_DIR"
EOF

az_run_cmd_on_vm "$VM_NGINX" "
sudo apt-get update -y
sudo apt-get remove -y nodejs libnode-dev || true
sudo apt-get autoremove -y || true
curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt-get install -y nodejs build-essential
"

az_run_cmd_on_vm "$VM_NGINX" "cat > /home/azureuser/spring-petclinic-angular/src/environments/environment.prod.ts <<'EOF'
export const environment = {
    production: true,
    REST_API_URL: '/petclinic/api/'
};
EOF"

az_run_cmd_on_vm "$VM_NGINX" "
cd /home/azureuser/spring-petclinic-angular &&
npm install --legacy-peer-deps &&
npm install -g @angular/cli &&
rm -rf dist/ &&
npx ng build --configuration production
"

# -------------------------------
# Nginx configuration
# -------------------------------

az_run_cmd_on_vm "$VM_NGINX" "sudo tee /etc/nginx/sites-available/petclinic.conf > /dev/null <<'EOF'
upstream backend_write {
    server ${BACKEND_WRITE_IP}:${BACKEND_PORT_WRITE};  # backend write + master DB
}

upstream backend_read {
    server ${BACKEND_READ_IP}:${BACKEND_PORT_READ};   # backend read + slave DB
}

# Map HTTP method to upstream
map \$request_method \$backend {
    default         http://backend_write;
    GET             http://backend_read;
}

server {
    listen 80;
    server_name _;

    root /var/www/petclinic;
    index index.html;

    # API proxy
    location /petclinic/api/ {
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;

        proxy_pass \$backend\$request_uri;

        proxy_connect_timeout 60s;
        proxy_send_timeout 60s;
        proxy_read_timeout 60s;
    }

    # Angular frontend fallback
    location /petclinic/ {
        try_files \$uri \$uri/ /index.html;
    }
}
EOF


sudo mkdir -p /var/www/petclinic &&
sudo rm -rf /var/www/petclinic/* &&
sudo cp -r /home/azureuser/spring-petclinic-angular/dist/* /var/www/petclinic/ &&
sudo chown -R www-data:www-data /var/www/petclinic &&
sudo chmod -R 755 /var/www/petclinic


sudo rm -f /etc/nginx/sites-enabled/default || true
sudo ln -sf /etc/nginx/sites-available/petclinic.conf /etc/nginx/sites-enabled/petclinic.conf
sudo nginx -t
sudo systemctl restart nginx
sudo ls -l /var/www/petclinic
"

echo "Deployment complete. Access the application at http://$NGINX_PUBLIC_IP"

fi
