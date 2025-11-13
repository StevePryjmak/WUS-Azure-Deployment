#!/usr/bin/env bash
set -euo pipefail

RG="petclinic-rg"
LOC="francecentral"        
VNET="petclinic-vnet"
PUB_SUBNET="public-subnet"
PRIV_SUBNET="private-subnet"

# VM sizes / images
VM_IMAGE="Ubuntu2204"          # Ubuntu 22.04/24.04
SIZE=${SIZE:-Standard_B1ms}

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


ensure_rg(){ az group create -n "$RG" -l "$LOC"  -o none; }
ensure_rg

# Network helpers: idempotent creation of VNet and subnets
ensure_vnet(){
    local vnet_addr=${1:-"10.0.0.0/16"}

    if az network vnet show -g "$RG" -n "$VNET" >/dev/null 2>&1; then
        echo "VNet $VNET already exists"
        return 0
    fi

    echo "Creating VNet $VNET ($vnet_addr) in resource group $RG..."
    az network vnet create \
        --resource-group "$RG" \
        --name "$VNET" \
        --address-prefix "$vnet_addr" \
        -o none
}

ensure_subnet(){
    local subnet_name=$1
    local subnet_prefix=$2

    if az network vnet subnet show -g "$RG" --vnet-name "$VNET" -n "$subnet_name" >/dev/null 2>&1; then
        echo "Subnet $subnet_name already exists in $VNET"
        return 0
    fi

    echo "Creating subnet $subnet_name ($subnet_prefix) in VNet $VNET..."
    az network vnet subnet create \
        --resource-group "$RG" \
        --vnet-name "$VNET" \
        --name "$subnet_name" \
        --address-prefixes "$subnet_prefix" \
        -o none
}

ensure_network(){
    local vnet_addr=${VNET_ADDR:-"10.0.0.0/16"}
    local pub_cidr=${PUB_CIDR:-"10.0.0.0/24"}
    local priv_cidr=${PRIV_CIDR:-"10.0.1.0/24"}

    ensure_vnet "$vnet_addr"
    ensure_subnet "$PUB_SUBNET" "$pub_cidr"
    ensure_subnet "$PRIV_SUBNET" "$priv_cidr"
}

ensure_network



# Idempotent NSG + rule helpers
ensure_nsg(){
    local nsg_name=$1
    if az network nsg show -g "$RG" -n "$nsg_name" >/dev/null 2>&1; then
        echo "NSG $nsg_name already exists"
        return 0
    fi
    echo "Creating NSG $nsg_name..."
    az network nsg create -g "$RG" -n "$nsg_name" -o none
}

# ensure_nsg_rule <nsg_name> <rule_name> [priority] [protocol] [direction] [source] [dest_ports] [access]
ensure_nsg_rule(){
    local nsg_name=$1
    local rule_name=$2
    local priority=${3:-1000}
    local protocol=${4:-Tcp}
    local direction=${5:-Inbound}
    local source=${6:-'*'}
    local dest_ports=${7:-80}
    local access=${8:-Allow}

    if az network nsg rule show -g "$RG" --nsg-name "$nsg_name" -n "$rule_name" >/dev/null 2>&1; then
        echo "NSG rule $rule_name already exists in $nsg_name"
        return 0
    fi

    echo "Creating NSG rule $rule_name in $nsg_name (ports: $dest_ports)..."
    az network nsg rule create -g "$RG" --nsg-name "$nsg_name" -n "$rule_name" \
      --priority "$priority" --protocol "$protocol" --direction "$direction" \
      --source-address-prefixes "$source" --destination-port-ranges "$dest_ports" \
      --access "$access" -o none
}

# Create NSGs and rules
ensure_nsg "nsg-public"
ensure_nsg_rule "nsg-public" "AllowHTTP" 1000 "Tcp" "Inbound" "*" 80 "Allow"
ensure_nsg_rule "nsg-public" "AllowSSH" 1001 "Tcp" "Inbound" "*" 22 "Allow"

ensure_nsg "nsg-private"



# VM ensure: always recreate VM (delete if exists, then create)
SSH_KEY_PATH="${HOME}/.ssh/petclinic_key"
SSH_PUB_KEY_PATH="${SSH_KEY_PATH}.pub"

# Ensure SSH key exists
if [ ! -f "$SSH_PUB_KEY_PATH" ]; then
    mkdir -p "${HOME}/.ssh"
    ssh-keygen -t rsa -b 4096 -f "$SSH_KEY_PATH" -N "" >/dev/null
fi

# ensure_vm <name> [subnet] [nsg] [public:true|false] [size] [image] [admin]
ensure_vm(){
    local vm_name=${1:?vm_name required}
    local subnet=${2:-$PRIV_SUBNET}
    local nsg=${3:-nsg-private}
    local public=${4:-false}
    local size=${5:-$SIZE}
    local image=${6:-$VM_IMAGE}
    local admin=${7:-azureuser}

    # if exists, delete (ignore errors)
    if az vm show -g "$RG" -n "$vm_name" >/dev/null 2>&1; then
        echo "VM '$vm_name' exists — deleting..."
        az vm delete -g "$RG" -n "$vm_name" --yes -o none || true
    fi

    echo "Creating VM '$vm_name' (subnet=$subnet nsg=$nsg public=$public)..."
    if [ "$public" = "true" ]; then
        az vm create -g "$RG" -n "$vm_name" \
            --image "$image" --size "$size" --vnet-name "$VNET" --subnet "$subnet" \
            --nsg "$nsg" --admin-username "$admin" \
            --ssh-key-value "$(cat "$SSH_PUB_KEY_PATH")" -o none
    else
        az vm create -g "$RG" -n "$vm_name" \
            --image "$image" --size "$size" --vnet-name "$VNET" --subnet "$subnet" \
            --nsg "$nsg" --public-ip-address "" --admin-username "$admin" \
            --ssh-key-value "$(cat "$SSH_PUB_KEY_PATH")" -o none
    fi
}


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








######################################################
# Still manual steps below
######################################################

# copy your SSH private key to nginx VM
scp -i ~/.ssh/petclinic_key ~/.ssh/petclinic_key azureuser@$(az vm show -d -g $RG -n $VM_NGINX --query publicIps -o tsv):~/.ssh/



ssh -i ~/.ssh/petclinic_key azureuser@4.211.152.153 # TODO: replace <NGINX_PUBLIC_IP> with actual IP

######################################################
# ON NGINX VM
######################################################

# TODO: refactor it to work in one script
chmod 600 ~/.ssh/petclinic_key
sudo apt update
sudo apt install -y nginx git curl nodejs npm
sudo systemctl enable nginx


# for testing
# node -v
# npm -v
# nginx -v

ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.4 

######################################################
# ON BACKEND_WRITE VM
######################################################

sudo apt update
sudo apt install -y openjdk-17-jdk maven mysql-server git

# for testing
# java -version
# mvn -v
# mysql --version


exit

######################################################
# ON NGINX VM
######################################################

ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.5

######################################################
# ON BACKEND_READ VM
######################################################
sudo apt update
sudo apt install -y openjdk-17-jdk maven mysql-server git

# for testing
# java -version
# mvn -v

exit

######################################################
# ON NGINX VM
######################################################

ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.4

######################################################
# ON BACKEND_WRITE VM
######################################################

sudo nano /etc/mysql/mysql.conf.d/mysqld.cnf
"
[mysqld]
# ------------------------------
# BASIC SETTINGS
# ------------------------------
user = mysql
pid-file = /var/run/mysqld/mysqld.pid
socket = /var/run/mysqld/mysqld.sock
port = 3306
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
"

sudo systemctl restart mysql
sudo systemctl status mysql

exit

######################################################
# ON NGINX VM
######################################################

ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.5

######################################################
# ON BACKEND_READ VM
######################################################

sudo nano /etc/mysql/mysql.conf.d/mysqld.cnf
"
[mysqld]
# ------------------------------
# BASIC SETTINGS
# ------------------------------
user = mysql
pid-file = /var/run/mysqld/mysqld.pid
socket = /var/run/mysqld/mysqld.sock
port = 3307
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
"

sudo systemctl restart mysql
sudo systemctl status mysql


exit

######################################################
# ON NGINX VM
######################################################
ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.4

######################################################
# ON BACKEND_WRITE VM
######################################################

sudo mysql -u root
"
DROP USER IF EXISTS 'replica'@'%';
CREATE USER 'replica'@'%' IDENTIFIED WITH mysql_native_password BY 'replica_pass';
GRANT REPLICATION SLAVE ON *.* TO 'replica'@'%';
FLUSH PRIVILEGES;

-- Make sure your petclinic database exists (create it if not)
CREATE DATABASE IF NOT EXISTS petclinic;

-- Check current binary log position (note both File and Position values)
SHOW MASTER STATUS;

"
exit

######################################################
# ON NGINX VM
######################################################
ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.4
######################################################
# ON BACKEND_READ VM
######################################################

sudo mysql -u root
"
STOP SLAVE;

CHANGE REPLICATION SOURCE TO
  SOURCE_HOST='10.0.1.4',
  SOURCE_PORT=3306,
  SOURCE_USER='replica',
  SOURCE_PASSWORD='replica_pass',
  SOURCE_LOG_FILE='mysql-bin.000001',
  SOURCE_LOG_POS=1240;

START SLAVE;

SHOW SLAVE STATUS\G

"

exit
######################################################
# ON NGINX VM
######################################################
ssh -i ~/.ssh/petclinic_key azureuser@10.0.1.4
######################################################
# ON BACKEND_WRITE VM
######################################################

sudo mysql -u root
"
-- Create the Petclinic database if not already created
CREATE DATABASE IF NOT EXISTS petclinic;

-- Create application user for Spring Petclinic
CREATE USER 'petclinic_user'@'%' IDENTIFIED WITH mysql_native_password BY 'petclinic_pwd';

-- Give all privileges on petclinic DB
GRANT ALL PRIVILEGES ON petclinic.* TO 'petclinic_user'@'%';

FLUSH PRIVILEGES;
EXIT;

"

git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
cd spring-petclinic-rest
./mvnw package -DskipTests
java -jar target/*.jar \
  --spring.profiles.active=mysql,spring-data-jpa \
  --server.port=8080 \
  --spring.datasource.url=jdbc:mysql://localhost:3306/petclinic \
  --spring.datasource.username=petclinic_user \
  --spring.datasource.password=petclinic_pwd \
  --spring.datasource.driver-class-name=com.mysql.cj.jdbc.Driver &



######################################################
# ON BACKEND_READ VM
######################################################
# sudo mysql -u root
# "CREATE DATABASE petclinic;"


git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
cd spring-petclinic-rest
./mvnw package -DskipTests

java -jar target/*.jar \
  --server.port=8081 \
  --spring.datasource.url=jdbc:mysql://localhost:3307/petclinic \
  --spring.datasource.username=petclinic_user \
  --spring.datasource.password=petclinic_pwd \
  --spring.datasource.driver-class-name=com.mysql.cj.jdbc.Driver \
  --spring.sql.init.mode=never \
  --spring.profiles.active=mysql,spring-data-jpa &




#Testing
curl http://10.0.1.4:8080/petclinic/api/vets

curl http://10.0.1.5:8081/petclinic/api/vets



######################################################
# ON NGINX VM
######################################################

# Angular

# Clone repository
git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
cd spring-petclinic-angular



sudo apt update
sudo apt remove -y nodejs libnode-dev
sudo apt autoremove -y

curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt-get install -y nodejs



nano src/environments/environment.prod.ts

"
export const environment = {
  production: true,
  REST_API_URL: '/petclinic/api/'   
};
"
# Install dependencies
npm install --legacy-peer-deps



npm run build -- --configuration production

sudo mkdir -p /var/www/petclinic
sudo rm -rf /var/www/petclinic/*
sudo cp -r dist/* /var/www/petclinic/
sudo chown -R www-data:www-data /var/www/petclinic
sudo chmod -R 755 /var/www/petclinic




# Configure NGINX
sudo nano /etc/nginx/sites-available/petclinic.conf
"
upstream backend_write {
    server 10.0.1.4:8080;  # backend write + master DB
}

upstream backend_read {
    server 10.0.1.5:8081;  # backend read + slave DB
}

# Map HTTP method to upstream
map $request_method $backend {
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
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;

        proxy_pass $backend$request_uri;

        proxy_connect_timeout 60s;
        proxy_send_timeout 60s;
        proxy_read_timeout 60s;
    }

    # Angular frontend fallback
    location /petclinic/ {
        try_files $uri $uri/ /index.html;
    }
}



"
sudo rm -f /etc/nginx/sites-enabled/default
sudo ls -l /etc/nginx/sites-enabled/
sudo ln -s /etc/nginx/sites-available/petclinic.conf /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl restart nginx
sudo systemctl reload nginx
sudo ls -l /var/www/petclinic




