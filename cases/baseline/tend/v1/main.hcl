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

systemd_service "journald" {
  name         = "systemd-journald"
  running      = true
  enabled      = false # systemd always starts it, so it has no [Install] section
  restarted_by = file.journald
}
