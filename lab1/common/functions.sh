ensure_rg(){
   az group create -l "$LOC" -n "$RG" -o none; 
}

vm_id(){
   az vm show -g "$RG" -n "$1" --query id -o tsv; 
}

vm_priv(){
   az vm list-ip-addresses -g "$RG" -n "$1" --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv; 
}

vm_pub(){  
  az vm list-ip-addresses -g "$RG" -n "$1" --query "[0].virtualMachine.network.publicIpAddresses[0].ipAddress" -o tsv;
}

run(){ 
  az vm run-command invoke --ids "$1" --command-id RunShellScript --scripts "$2" -o none;
}

ensure_vnet() {
    
    local vnet_name=$1
    local vnet_addr=$2  # Default address if not provided

    if az network vnet show -g "$RG" -n "$vnet_name" >/dev/null 2>&1; then
        echo "VNet $vnet_name already exists"
        return 0
    fi

    echo "Creating VNet $vnet_name ($vnet_addr) in resource group $RG..."
    az network vnet create \
        --resource-group "$RG" \
        --name "$vnet_name" \
        --address-prefixes "$vnet_addr" \
        -o none
}

ensure_subnet() {
    local subnet_name=$1
    local subnet_prefix=$2
    local vnet_name=${3:-$VNET}

    if az network vnet subnet show -g "$RG" --vnet-name "$vnet_name" -n "$subnet_name" >/dev/null 2>&1; then
        echo "Subnet $subnet_name already exists in VNet $vnet_name"
        return 0
    fi

    echo "Creating subnet $subnet_name ($subnet_prefix) in VNet $vnet_name..."
    az network vnet subnet create \
        --resource-group "$RG" \
        --vnet-name "$vnet_name" \
        --name "$subnet_name" \
        --address-prefixes "$subnet_prefix" \
        -o none
}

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
    local source=${4:-'*'}
    local dest_ports=${5:-80}

    if az network nsg rule show -g "$RG" --nsg-name "$nsg_name" -n "$rule_name" >/dev/null 2>&1; then
        echo "NSG rule $rule_name already exists in $nsg_name"
        return 0
    fi

    echo "Creating NSG rule $rule_name in $nsg_name (ports: $dest_ports)..."
    az network nsg rule create -g "$RG" --nsg-name "$nsg_name" -n "$rule_name" \
      --priority "$priority" --protocol "Tcp" --direction "Inbound" \
      --source-address-prefixes "$source" --destination-port-ranges $dest_ports \
      --access "Allow" -o none
}

run_remote_script() {
  local id_or_name="$1"; shift
  local script_path="$1"; shift
  local vm_name=""

  if [[ "$id_or_name" == "/subscriptions/"* ]]; then
    vm_name=$(echo "$id_or_name" | sed -n 's|.*/virtualMachines/\([^/]*\)$|\1|p')
  else
    vm_name="$id_or_name"
  fi

  echo "Running script on $vm_name: $script_path"
  echo "Parameters count: $#, Parameters: $@"

  if [[ $# -gt 0 ]]; then
    az vm run-command invoke \
        --resource-group "$RG" \
        --name "$vm_name" \
        --command-id RunShellScript \
        --scripts @"$script_path" \
        --parameters $@ \
        --output table

      local exit_code=$?
  else
        az vm run-command invoke \
        --resource-group "$RG" \
        --name "$vm_name" \
        --command-id RunShellScript \
        --scripts @"$script_path" \
        --output table

      local exit_code=$?
    fi

  if [ $exit_code -eq 0 ]; then
    echo "Command executed successfully"
  else
    echo "Command failed with exit code $exit_code"
  fi

  return $exit_code
}

# ensure_vm <vm_name> [subnet] [nsg] [public:true|false] [image] [admin]
ensure_vm() {
    local vm_name=${1:?vm_name required}
    local subnet=${2:-$SUB_APP}      # default subnet from first version
    local nsg=${3:-nsg-default}
    local public=${4:-false}

    # if exists, delete (ignore errors)
    if az vm show -g "$RG" -n "$vm_name" >/dev/null 2>&1; then
        echo "VM '$vm_name' exists — deleting..."
        az vm delete -g "$RG" -n "$vm_name" --yes -o none || true
    fi

    # Ensure NSG exists (from original version)
    if ! az network nsg show -g "$RG" -n "$nsg" >/dev/null 2>&1; then
        echo "Creating NSG '$nsg'..."
        az network nsg create -g "$RG" -n "$nsg" -o none
    fi

    echo "Creating VM '$vm_name' (subnet=$subnet nsg=$nsg public=$public)..."

    if [[ "$public" == "true" ]]; then
        az vm create -g "$RG" -n "$vm_name" \
            --image "Ubuntu2204" --size "$SIZE" \
            --admin-username "$ADMIN" \
            --generate-ssh-keys \
            --vnet-name "$VNET" \
            --subnet "$subnet" \
            --nsg "$nsg" \
            -o none
    else
        az vm create -g "$RG" -n "$vm_name" \
            --image "Ubuntu2204" --size "$SIZE" \
            --admin-username "$ADMIN" \
            --generate-ssh-keys \
            --vnet-name "$VNET" \
            --subnet "$subnet" \
            --nsg "$nsg" \
            --public-ip-address "" \
            -o none
    fi
}
