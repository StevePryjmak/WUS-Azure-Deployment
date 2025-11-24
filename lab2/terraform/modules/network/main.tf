resource "azurerm_virtual_network" "vnet" {
  name                = "petclinic-vnet"
  address_space       = [var.vnet_cidr]
  resource_group_name = var.resource_group_name
  location            = var.location
}

resource "azurerm_subnet" "subnets" {
  for_each             = var.subnet_list
  name                 = each.key
  address_prefixes     = [each.value]
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.vnet.name
}


