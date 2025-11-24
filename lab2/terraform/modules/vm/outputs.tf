output "private_ip" {
  value = azurerm_network_interface.nic.private_ip_address
}

output "public_ip" {
  value = var.public_ip ? azurerm_public_ip.pip[0].ip_address : null
}
