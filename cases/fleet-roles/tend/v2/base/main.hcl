# The people who run the fleet: key-only logins in the group ops, which may
# sudo without a password. Each has their public key in files/<name>.pub.
# Taking someone out of local.operators deletes their account and home.

locals {
  operators = toset(["carol", "deploy"])
}

group "ops" {
  name = "ops"
}

user "operator" {
  for_each = local.operators
  name     = each.key
  home     = "/home/${each.key}"
  shell    = "/bin/bash"
  groups   = [group.ops.name]
}

directory "home" {
  for_each = local.operators
  path     = user.operator[each.key].home
  owner    = each.key
  group    = each.key
  mode     = "0750"
}

directory "ssh" {
  for_each = local.operators
  path     = "${directory.home[each.key].path}/.ssh"
  owner    = each.key
  group    = each.key
  mode     = "0700"
}

file "authorized_keys" {
  for_each = local.operators
  path     = "${directory.ssh[each.key].path}/authorized_keys"
  owner    = each.key
  group    = each.key
  mode     = "0600"
  content  = file("files/${each.key}.pub")
}

file "ops_sudoers" {
  path     = "/etc/sudoers.d/ops"
  mode     = "0440"
  content  = "%${group.ops.name} ALL=(ALL) NOPASSWD:ALL\n"
  validate = "visudo -cf %s"
}

variable "role" {
  description = "What the host is for: the name of its group in the fleet file."
}

file "motd" {
  path = "/etc/motd"
  content = templatefile("templates/motd.tmpl", {
    name = fleet.host.name
    role = var.role
  })
}

# Every host finds the others, and itself, by name.

variable "address" {
  description = "The host's address. The configs of other hosts read it from fleet."
}

hosts_entry "fleet" {
  for_each = fleet.hosts
  address  = each.value.vars.address
  names    = [each.key]
}
