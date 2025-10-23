#!/usr/bin/env bash
set -euo pipefail


MODE="split"                  # single | split | custom
FRONT_PORT=80                 # HTTP port
BACK_PORT=8080
DB_PORT=3306                  # MySQL port

LOCATION="francecentral"
RESOURCE_GROUP="rg-petclinic"

VNET_NAME="vnet-petclinic"
ADDRESS_SPACE="10.0.0.0/16"

SUBNET_WEB_NAME="subnet-web"
SUBNET_WEB_CIDR="10.0.1.0/24"

SUBNET_APP_NAME="subnet-app"
SUBNET_APP_CIDR="10.0.2.0/24"

NSG_WEB_NAME="nsg-web"
NSG_APP_NAME="nsg-app"

# NICs & PIPs (default names; we may create only some of them depending on MODE)
NIC_WEB_NAME="nic-web"
NIC_BACK_NAME="nic-back"
NIC_DB_NAME="nic-db"
PIP_WEB_NAME="pip-web"

# VMs
VM_WEB_NAME="vm-web"
VM_BACK_NAME="vm-backend"
VM_DB_NAME="vm-db"

# "single" mode names
VM_ALL_NAME="vm-all"
NIC_ALL_NAME="nic-all"
PIP_ALL_NAME="pip-all"

# "custom" mode names
VM_APP_NAME="vm-app"     # frontend+backend together
NIC_APP_NAME="nic-app"
PIP_APP_NAME="pip-app"

VM_SIZE="Standard_B1ms"
ADMIN_USER="azureuser"


for arg in "$@"; do
  case "$arg" in
    --mode=*) MODE="${arg#*=}";;
    --front-port=*) FRONT_PORT="${arg#*=}";;
    --back-port=*) BACK_PORT="${arg#*=}";;
    --db-port=*) DB_PORT="${arg#*=}";;
    --location=*) LOCATION="${arg#*=}";;
    --rg=*) RESOURCE_GROUP="${arg#*=}";;
    --allow-ssh-from=*) ALLOW_SSH_FROM="${arg#*=}";;
    -h|--help) usage; exit 0;;
    *) echo "Unknown arg: $arg"; usage; exit 1;;
  esac
done

case "$MODE" in
  single|split|custom) :;;
  *) echo "Invalid --mode: $MODE (expected: single|split|custom)"; exit 1;;
esac


#Resource Group
az group create --name "${RESOURCE_GROUP}" --location "${LOCATION}" --output none


# VNet & Subnets
az network vnet create --resource-group "${RESOURCE_GROUP}" --name "${VNET_NAME}" \--address-prefix "${ADDRESS_SPACE}" --subnet-name "${SUBNET_APP_NAME}" --subnet-prefix "${SUBNET_APP_CIDR}" --output none

az network vnet subnet create  --resource-group "${RESOURCE_GROUP}" --vnet-name "${VNET_NAME}" --name "${SUBNET_WEB_NAME}" --address-prefixes "${SUBNET_WEB_CIDR}" --output none

# NSGs & Rules

# NSG for the web allow only front port from the Internet
az network nsg create --resource-group "${RESOURCE_GROUP}" --name "${NSG_WEB_NAME}" --location "${LOCATION}" --output none

az network nsg rule create --resource-group "${RESOURCE_GROUP}" --nsg-name "${NSG_WEB_NAME}" --name "allow-http-${FRONT_PORT}" --priority 100 --direction Inbound --access Allow --protocol Tcp \
  --source-address-prefixes "*" --source-port-ranges "*" --destination-address-prefixes "*" --destination-port-ranges "${FRONT_PORT}" --output none

# NSG for the app defaults allow VNet internal traffic
az network nsg create --resource-group "${RESOURCE_GROUP}" --name "${NSG_APP_NAME}" --location "${LOCATION}" --output none

# Attach NSGs to subnets
az network vnet subnet update --resource-group "${RESOURCE_GROUP}" --vnet-name "${VNET_NAME}" --name "${SUBNET_WEB_NAME}" --network-security-group "${NSG_WEB_NAME}" --output none

az network vnet subnet update --resource-group "${RESOURCE_GROUP}" --vnet-name "${VNET_NAME}" --name "${SUBNET_APP_NAME}" --network-security-group "${NSG_APP_NAME}" --output none


# Create NICs and Public IPs (depends on MODE)

create_public_ip() {
  az network public-ip create --resource-group "${RESOURCE_GROUP}" --name "$1" --location "${LOCATION}" --sku Standard --allocation-method Static --version IPv4 --output none
}

case "$MODE" in
  single)
    create_public_ip "${PIP_ALL_NAME}"
    az network nic create --resource-group "${RESOURCE_GROUP}" --name "${NIC_ALL_NAME}" --vnet-name "${VNET_NAME}" --subnet "${SUBNET_WEB_NAME}" --public-ip-address "${PIP_ALL_NAME}" --output none
    ;;
  split)
    create_public_ip "${PIP_WEB_NAME}"
    az network nic create --resource-group "${RESOURCE_GROUP}" --name "${NIC_WEB_NAME}" --vnet-name "${VNET_NAME}" --subnet "${SUBNET_WEB_NAME}" --public-ip-address "${PIP_WEB_NAME}" --output none
    az network nic create --resource-group "${RESOURCE_GROUP}" --name "${NIC_BACK_NAME}" --vnet-name "${VNET_NAME}" --subnet "${SUBNET_APP_NAME}" --output none
    az network nic create --resource-group "${RESOURCE_GROUP}" --name "${NIC_DB_NAME}" --vnet-name "${VNET_NAME}" --subnet "${SUBNET_APP_NAME}" --output none
    ;;
  custom)
    create_public_ip "${PIP_APP_NAME}"
    az network nic create --resource-group "${RESOURCE_GROUP}" --name "${NIC_APP_NAME}" --vnet-name "${VNET_NAME}" --subnet "${SUBNET_WEB_NAME}" --public-ip-address "${PIP_APP_NAME}" --output none
    az network nic create --resource-group "${RESOURCE_GROUP}" --name "${NIC_DB_NAME}" --vnet-name "${VNET_NAME}" --subnet "${SUBNET_APP_NAME}" --output none
    ;;
esac


# VMs (depends on MODE)


create_vm() {
  local vm_name="$1"
  local nic_name="$2"
  az vm create --resource-group "${RESOURCE_GROUP}" --name "${vm_name}" --image "Ubuntu2204" --size "${VM_SIZE}" --nics "${nic_name}" --admin-username "${ADMIN_USER}" --generate-ssh-keys --output none
}

case "$MODE" in
  single)
    create_vm "${VM_ALL_NAME}" "${NIC_ALL_NAME}"
    ;;
  split)
    create_vm "${VM_WEB_NAME}" "${NIC_WEB_NAME}"
    create_vm "${VM_BACK_NAME}" "${NIC_BACK_NAME}"
    create_vm "${VM_DB_NAME}" "${NIC_DB_NAME}"
    ;;
  custom)
    create_vm "${VM_APP_NAME}" "${NIC_APP_NAME}"   # frontend+backend together
    create_vm "${VM_DB_NAME}"  "${NIC_DB_NAME}"    # db alone
    ;;
esac


# Output key IPs

get_public_ip() {
  az network public-ip show --resource-group "${RESOURCE_GROUP}" --name "$1" \--query "ipAddress" --output tsv || true
}

get_private_ip_from_vm() {
  az vm list-ip-addresses --resource-group "${RESOURCE_GROUP}" --name "$1" --query "[].virtualMachine.network.privateIpAddresses[0]" --output tsv || true
}


case "$MODE" in
  single)
    WEB_IP="$(get_public_ip "${PIP_ALL_NAME}")"
    echo "ALL-IN-ONE public IP : ${WEB_IP}"
    ;;
  split)
    WEB_IP="$(get_public_ip "${PIP_WEB_NAME}")"
    BACK_IP="$(get_private_ip_from_vm "${VM_BACK_NAME}")"
    DB_IP="$(get_private_ip_from_vm "${VM_DB_NAME}")"
    echo "WEB  public IP : ${WEB_IP}"
    echo "BACK private IP: ${BACK_IP}"
    echo "DB   private IP: ${DB_IP}"
    ;;
  custom)
    APP_IP="$(get_public_ip "${PIP_APP_NAME}")"
    DB_IP="$(get_private_ip_from_vm "${VM_DB_NAME}")"
    echo "APP (front+back) public IP: ${APP_IP}"
    echo "DB                private IP: ${DB_IP}"
    ;;
esac
