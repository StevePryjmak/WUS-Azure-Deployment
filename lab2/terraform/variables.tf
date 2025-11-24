variable "project_name" {
  type        = string
  default     = "petclinic"
}

variable "location" {
  type        = string
  default     = "norwayeast"
}

variable "resource_group_name" {
  type        = string
  default     = "petclinic-rg"
}

variable "deployment_mode" {
  type        = string
  description = "single | multi"
  default     = "single"
}

variable "admin_username" {
  type    = string
  default = "azureuser"
}

variable "vm_size" {
  type    = string
  default = "Standard_B1ms"
}

variable "vnet_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "subnets" {
  type = map(string)
  default = {
    public  = "10.0.1.0/24"
    private = "10.0.2.0/24"
  }
}

variable "vm_roles" {
  type = map(object({
    subnet = string
    nsg = string
    public_ip = bool
  }))

  default = {
    web = {
      subnet = "public"
      nsg = "web"
      public_ip = true
    }
    backend = {
      subnet = "private"
      nsg = "back"
      public_ip = true
    }
    db = {
      subnet = "private"
      nsg = "db"
      public_ip = true
    }
  }
}

variable "nsg_configs" {
  type = set(string)
}

variable "nsg_rules" {
  type = map(list(object({
    port = number
    priority = number
  })))

  default = {
    web     = [{ port = 80, priority=100 }, { port = 22, priority=110 }],
  }
}
