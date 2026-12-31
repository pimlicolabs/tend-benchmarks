timezone "host" {
  zone = "Etc/UTC"
}

apt_package "baseline" {
  for_each = toset(["unzip", "zip", "iotop", "acl", "fail2ban"])
  name     = each.key
}

systemd_service "fail2ban" {
  name       = "fail2ban"
  running    = true
  depends_on = apt_package.baseline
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
