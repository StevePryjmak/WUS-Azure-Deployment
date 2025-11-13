# Azure / deployment parameters
RG="petclinic-rg"
LOC="francecentral"        
VNET="petclinic-vnet"
PUB_SUBNET="public-subnet"
PRIV_SUBNET="private-subnet"

# VM sizes / images
VM_IMAGE="Ubuntu2204"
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



# Create Resource Group
az group create --name $RG --location $LOC

# Create Virtual Network and public subnet
az network vnet create \
  --resource-group $RG \
  --name $VNET \
  --address-prefix 10.0.0.0/16 \
  --subnet-name $PUB_SUBNET \
  --subnet-prefix 10.0.0.0/24

# Create private subnet
az network vnet subnet create \
  --resource-group $RG \
  --vnet-name $VNET \
  --name $PRIV_SUBNET \
  --address-prefix 10.0.1.0/24



# Create NSG for public subnet
az network nsg create -g $RG -n nsg-public

# Allow HTTP (port 80)
az network nsg rule create -g $RG --nsg-name nsg-public -n AllowHTTP \
  --priority 1000 --protocol Tcp --direction Inbound \
  --source-address-prefixes '*' --destination-port-ranges 80 --access Allow

# Allow SSH (port 22)
az network nsg rule create -g $RG --nsg-name nsg-public -n AllowSSH \
  --priority 1001 --protocol Tcp --direction Inbound \
  --source-address-prefixes '*' --destination-port-ranges 22 --access Allow

# Create NSG for private subnet
az network nsg create -g $RG -n nsg-private



# create VMs
SSH_KEY_PATH="$HOME/.ssh/petclinic_key"
SSH_PUB_KEY_PATH="$HOME/.ssh/petclinic_key.pub"

# Ensure key exists
if [ ! -f "$SSH_PUB_KEY_PATH" ]; then
    mkdir -p "$HOME/.ssh"
    ssh-keygen -t rsa -b 4096 -f "$SSH_KEY_PATH" -N ""
fi


# Create NGINX VM in public subnet
az vm create \
  -g $RG \
  -n $VM_NGINX \
  --image $VM_IMAGE \
  --size $SIZE \
  --vnet-name $VNET \
  --subnet $PUB_SUBNET \
  --public-ip-sku Standard \
  --nsg nsg-public \
  --admin-username azureuser \
  --ssh-key-value "$(cat $SSH_PUB_KEY_PATH)"


# Create Backend Write VM in private subnet
az vm create -g $RG -n $VM_BACKEND_WRITE \
  --image $VM_IMAGE \
  --size $SIZE \
  --vnet-name $VNET \
  --subnet $PRIV_SUBNET \
  --nsg nsg-private \
  --public-ip-address "" \
  --admin-username azureuser \
  --ssh-key-value "$(cat $SSH_PUB_KEY_PATH)"

# Create Backend Read VM in private subnet
az vm create -g $RG -n $VM_BACKEND_READ \
  --image $VM_IMAGE \
  --size $SIZE \
  --vnet-name $VNET \
  --subnet $PRIV_SUBNET \
  --nsg nsg-private \
  --public-ip-address "" \
  --admin-username azureuser \
  --ssh-key-value "$(cat $SSH_PUB_KEY_PATH)"


echo "Public IP of nginx:"  
az vm show -d -g $RG -n $VM_NGINX --query publicIps -o tsv

echo "Private IPs of other VMs:"
az vm show -d -g $RG -n $VM_BACKEND_WRITE --query privateIps -o tsv
az vm show -d -g $RG -n $VM_BACKEND_READ --query privateIps -o tsv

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




