timezone "host" {
  zone = "Europe/Berlin"
}

apt_package "baseline" {
  for_each = toset(["unzip", "zip", "iotop", "acl"])
  name     = each.key
}

locals {
  role = "web"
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
    SystemMaxUse=200M
  EOT
}

# journald has no reload: a changed drop-in takes a restart.
systemd_service "journald" {
  name         = "systemd-journald"
  enabled      = false # systemd always starts it, so it has no [Install] section
  restarted_by = file.journald
}
