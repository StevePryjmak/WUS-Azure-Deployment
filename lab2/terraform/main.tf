terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id = "f5570ed5-8ea5-4fe2-9967-9c5195226829"
}

# -----------------------
# RESOURCE GROUP
# -----------------------
resource "azurerm_resource_group" "rg" {
  name     = var.resource_group_name
  location = var.location
}

# -----------------------
# NETWORKING MODULE
# -----------------------
module "network" {
  source              = "./modules/network"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  vnet_cidr    = var.vnet_cidr
  subnet_list  = var.subnets
}

# -----------------------
# NSG
# -----------------------
module "nsg" {
  source               = "./modules/nsg"
  resource_group_name  = azurerm_resource_group.rg.name
  location             = azurerm_resource_group.rg.location

  nsg_configs = var.nsg_configs
  nsg_rules = var.nsg_rules
}

# -----------------------
# VM CREATION
# -----------------------

module "vm" {
  for_each = var.vm_roles

  source = "./modules/vm"

  resource_group_name  = azurerm_resource_group.rg.name
  location             = azurerm_resource_group.rg.location
  vm_name              = "${var.project_name}-${each.key}"
  size                 = var.vm_size
  admin_username       = var.admin_username
  subnet_id            = module.network.subnet_ids[each.value.subnet]
  nsg_id               = module.nsg.nsg_ids[each.value.nsg]
  public_ip            = try(each.value.public_ip, false)
}
