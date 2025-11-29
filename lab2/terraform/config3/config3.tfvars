deployment_mode = "multi"

subnets = {
  public  = "10.0.1.0/24"
}

nsg_configs = [
  "public",
  "private",
]

nsg_rules = {
  public     = [{ port = 80, priority=100 }, { port = 22, priority=110 }],
  private  = [{ port = 22, priority=110 }],
}

vm_roles = {
  web = {
    subnet = "public"
    nsg = "public"
    public_ip = true
  }
  backend = {
    subnet = "public"
    nsg = "private"
    public_ip = false
  }
  db = {
    subnet = "public"
    nsg = "private"
    public_ip = false
  }
  dbSlave = {
    subnet = "public"
    nsg = "private"
    public_ip = false
  }
}