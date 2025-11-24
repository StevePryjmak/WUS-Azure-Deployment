variable "resource_group_name" {
  type        = string
  description = "Name of the resource group."
}

variable "location" {
  type        = string
  description = "Azure region."
}

variable "vm_name" {
  type        = string
  description = "Name of the virtual machine."
}

variable "size" {
  type        = string
  description = "Azure VM size."
}

variable "admin_username" {
  type        = string
  description = "Admin username for the VM."
}

variable "subnet_id" {
  type        = string
  description = "Subnet ID where VM NIC is placed."
}

variable "nsg_id" {
  type        = string
  description = "NSG ID associated with this VM."
}

variable "public_ip" {
  type        = bool
  description = "Whether to create a public IP."
  default     = false
}
