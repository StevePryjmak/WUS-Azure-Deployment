
subnets = {
  public  = "10.0.1.0/24"
}

nsg_configs = [
  "web",
  "back",
  "db"
]

nsg_rules = {
    web     = [{ port = 80, priority=100 }, { port = 22, priority=110 }],
    back     = [{ port = 22, priority=110 }],
    db     = [{ port = 22, priority=110 }],
}

vm_roles = {
  web = {
    subnet = "public"
    nsg = "web"
    public_ip = true
  }
  backend = {
    subnet = "public"
    nsg = "back"
    public_ip = false
  }
  db = {
    subnet = "public"
    nsg = "db"
    public_ip = false
  }
}