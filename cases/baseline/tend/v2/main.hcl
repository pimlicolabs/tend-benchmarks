# The system timezone, exactly UTC: the timezone resource would write Etc/UTC,
# the zone that UTC is an alias of on Ubuntu. timedatectl sets the
# /etc/localtime link and tells systemd-timedated, which a symlink resource
# would leave with the old zone; Ubuntu also keeps the zone's name in
# /etc/timezone, which timedatectl leaves alone.

locals {
  timezone = "UTC"
}

# Nothing to undo: when it leaves the config, the zone stays as it is, as with
# the timezone resource.
exec "timezone" {
  command      = "timedatectl set-timezone ${local.timezone}"
  unless       = "test \"$(timedatectl show -p Timezone --value)\" = ${local.timezone}"
  irreversible = true
}

file "timezone" {
  path    = "/etc/timezone"
  content = "${local.timezone}\n"
}

apt_package "baseline" {
  for_each = toset(["unzip", "zip", "acl"])
  name     = each.key
}

# fail2ban with the package's configuration, which enables the sshd jail.

apt_package "fail2ban" {
  name = "fail2ban"
}

systemd_service "fail2ban" {
  name       = "fail2ban"
  depends_on = apt_package.fail2ban
}

locals {
  role = "api"
}

file "motd" {
  path = "/etc/motd"
  content = templatefile("templates/motd.tmpl", {
    hostname = host.hostname
    role     = local.role
  })
}

# A cap on the journal's disk usage, in a journald drop-in.

directory "journald_conf_d" {
  path = "/etc/systemd/journald.conf.d"
}

file "journald" {
  path    = "${directory.journald_conf_d.path}/50-bench.conf"
  content = <<-EOT
    [Journal]
    SystemMaxUse=500M
  EOT
}

# journald has no reload: a changed drop-in takes a restart.
systemd_service "journald" {
  name         = "systemd-journald"
  enabled      = false # systemd always starts it, so it has no [Install] section
  restarted_by = file.journald
}
