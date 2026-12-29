# What each role gets. Which hosts there are, and the role of each, is in
# hosts.json, which Terraform writes.

group "all" {
  config = ["./base"]
}

group "web" {
  config = ["./web"]
}

group "db" {
  config = ["./db"]
  vars   = { maxmemory = "128mb" }
}

# Hosts without a job of their own.
group "spare" {}

hosts {
  for_each = { for h in jsondecode(file("hosts.json")) : h.name => h }
  ssh      = each.value.address
  groups   = [each.value.role]
  vars     = { address = each.value.address, role = each.value.role }
}
