
subnets = {
  public  = "10.0.1.0/24"
}

nsg_configs = [
  "all",
]

nsg_rules = {
    all     = [{ port = 80, priority=100 }, { port = 22, priority=110 }],
}

vm_roles = {
  all = {
    subnet = "public"
    nsg = "all"
    public_ip = true
  }
}