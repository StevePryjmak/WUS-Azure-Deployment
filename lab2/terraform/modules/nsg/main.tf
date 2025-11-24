resource "azurerm_network_security_group" "nsg" {
  for_each            = var.nsg_configs
  name                = "nsg-${each.key}"
  location            = var.location
  resource_group_name = var.resource_group_name
}

locals {
  nsg_rules = {
    for r in flatten([
      for group_name, rules in var.nsg_rules : [
        for rule_obj in rules : {
          key      = "${group_name}-${rule_obj.port}"
          group    = group_name
          port     = rule_obj.port
          priority = rule_obj.priority
        }
      ]
    ]) :
    r.key => {
      group    = r.group
      port     = r.port
      priority = r.priority
    }
  }
}


resource "azurerm_network_security_rule" "rule" {
  for_each = local.nsg_rules

  name                        = "allow-${each.value.group}-${each.value.port}"
  priority                    = each.value.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = each.value.port
  source_address_prefix       = "*"
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group_name
  network_security_group_name = azurerm_network_security_group.nsg[each.value.group].name
}