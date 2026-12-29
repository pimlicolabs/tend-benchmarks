locals {
  admins = {
    alice = ["alice.pub", "alice-2.pub"]
    carol = ["carol.pub"]
  }
}

group "admins" {
  name = "admins"
}

user "admin" {
  for_each = local.admins
  name     = each.key
  home     = "/home/${each.key}"
  shell    = "/bin/bash"
  groups   = [group.admins.name]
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
  content  = "%${group.admins.name} ALL=(ALL) NOPASSWD:ALL\n"
  validate = "visudo -cf %s"
}

# 10-: sshd keeps the first value it reads, and the image has drop-ins too.
file "sshd_hardening" {
  path     = "/etc/ssh/sshd_config.d/10-hardening.conf"
  content  = <<-EOT
    PasswordAuthentication no
    PermitRootLogin prohibit-password
    X11Forwarding no
    MaxAuthTries 5
  EOT
  validate = "/usr/sbin/sshd -t -f %s"
}

# A reload checks the config first, so a broken one leaves sshd running.
systemd_service "ssh" {
  name        = "ssh"
  running     = true
  enabled     = false # Ubuntu enables ssh.socket, which starts it
  reloaded_by = file.sshd_hardening
}
