variable "resource_group_name" {
  type        = string
  description = "Name of the resource group."
}

variable "location" {
  type        = string
  description = "Azure region for all resources."
}

variable "vnet_cidr" {
  type        = string
  description = "CIDR block for the virtual network."
}

variable "subnet_list" {
  type = map(string)
  description = "Map of subnet names and CIDR ranges."
}

