deployment_mode = "multi"

subnets = {
  public  = "10.0.1.0/24"
  private = "10.0.2.0/24"
}

nsg_configs = [
  "public",
  "private",
]

nsg_rules = {
  public     = [{ port = 80, priority=100 }, { port = 22, priority=110 }],
}

vm_roles = {
  ngnix = {
    subnet = "public"
    nsg = "public"
    public_ip = true
  }
  backendWrite = {
    subnet = "private"
    nsg = "private"
    public_ip = false
  }
  backendRead = {
    subnet = "private"
    nsg = "private"
    public_ip = false
  }
  db_master = {
    subnet = "private"
    nsg = "private"
    public_ip = false
  }
  db_slave = {
    subnet = "private"
    nsg = "private"
    public_ip = false
  }	
}