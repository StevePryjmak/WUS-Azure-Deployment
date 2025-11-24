output "vm_public_ips" {
  value = { for k, v in module.vm : k => v.public_ip }
}

output "vm_private_ips" {
  value = { for k, v in module.vm : k => v.private_ip }
}

