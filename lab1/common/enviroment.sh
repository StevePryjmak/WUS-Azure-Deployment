CONFIG=1

SIZE=${SIZE:-Standard_B1ms}
ADMIN=${ADMIN:-azureuser}

# Azure settings
RG=${RG:-rg-petclinic}
LOC=${LOC:-norwayeast}

# Network configuration
VNET=${VNET:-vnet-petclinic}
PUB_SUBNET="public-subnet"
PRIV_SUBNET="private-subnet"
NETWORK_RANGE="10.0.0.0/16"
SUBNET_PUBLIC_RANGE="10.0.1.0/24"
SUBNET_PRIVATE_RANGE="10.0.2.0/24"

# Virtual machines (names)
VM_WEB=${VM_WEB:-vm-web}
VM_BACK=${VM_BACK:-vm-backend}
VM_DB=${VM_DB:-vm-db}
VM_DB_SLAVE=${VM_DB_SLAVE:-vm-db-slave}

# Ports
FRONT_PORT=${FRONT_PORT:-80}
BACK_PORT=${BACK_PORT:-8080}
DB_PORT=${DB_PORT:-3306}

#Database
DB_USER=${DB_USER:-petuser}
DB_PASS=${DB_PASS:-petpass}
DB_NAME=${DB_NAME:-petclinic}

#IP's
DB_IP_OVERRIDE=${DB_IP_OVERRIDE:-}
BACK_IP_OVERRIDE=${BACK_IP_OVERRIDE:-}
LOOPBACK=${LOOPBACK:-127.0.0.1}

MODE=${MODE:-triple}
