variable "resource_group_name" {
  type        = string
  description = "Name of the resource group."
}

variable "location" {
  type        = string
  description = "Azure region."
}


variable "nsg_configs" {
  type = set(string)
}

variable "nsg_rules" {
  type = map(
    list(
      object({
        port = number
        priority = number
      })
    )
  )
  description = "Map defining NSG name and list of allowed ports."
}
