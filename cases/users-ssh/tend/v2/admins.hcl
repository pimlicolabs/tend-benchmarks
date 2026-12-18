# Admin accounts: key-only logins in the group admins, which may sudo
# without a password. Removing someone from local.admins deletes their
# account, private group and home.

locals {
  # Each admin's public keys, from files/, in authorized_keys order.
  admins = {
    alice = ["alice.pub", "alice-2.pub"]
    carol = ["carol.pub"]
  }
}

# tend has no group resource, and user has no groups attribute.
exec "admins_group" {
  command = "groupadd admins"
  unless  = "getent group admins"
  undo    = "groupdel admins"
}

user "admin" {
  for_each = local.admins
  name     = each.key
  home     = "/home/${each.key}"
  shell    = "/bin/bash"
}

exec "admins_member" {
  for_each   = local.admins
  command    = "gpasswd -a ${each.key} admins"
  unless     = "id -nG ${each.key} | grep -qw admins"
  undo       = "gpasswd -d ${each.key} admins"
  depends_on = [exec.admins_group, user.admin]
}

directory "home" {
  for_each = local.admins
  path     = user.admin[each.key].home
  owner    = each.key
  group    = each.key
  mode     = "0750"
}

directory "ssh" {
  for_each = local.admins
  path     = "${directory.home[each.key].path}/.ssh"
  owner    = each.key
  group    = each.key
  mode     = "0700"
}

file "authorized_keys" {
  for_each = local.admins
  path     = "${directory.ssh[each.key].path}/authorized_keys"
  owner    = each.key
  group    = each.key
  mode     = "0600"
  content  = join("", [for key in each.value : file("files/${key}")])
}

file "admins_sudoers" {
  path     = "/etc/sudoers.d/admins"
  mode     = "0440"
  content  = "%admins ALL=(ALL) NOPASSWD:ALL\n"
  validate = "visudo -cf %s"
}
