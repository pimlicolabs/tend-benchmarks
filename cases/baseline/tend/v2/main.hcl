locals {
  timezone = "UTC"
}

# Not the timezone resource: it would write Etc/UTC, the zone that UTC is an
# alias of. timedatectl leaves Ubuntu's /etc/timezone alone.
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

apt_package "fail2ban" {
  name = "fail2ban"
}

systemd_service "fail2ban" {
  name       = "fail2ban"
  running    = true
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

systemd_service "journald" {
  name         = "systemd-journald"
  running      = true
  enabled      = false # systemd always starts it, so it has no [Install] section
  restarted_by = file.journald
}
