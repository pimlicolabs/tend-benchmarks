# A journald drop-in. journald has no reload, so a changed drop-in restarts it.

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
  name = "systemd-journald"
  # A static unit: systemd starts it, and it cannot be enabled.
  enabled  = false
  triggers = [file.journald]
}
