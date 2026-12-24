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
#
# Not triggered_by on a systemd_service "systemd-journald": tend fires no
# triggers in the run that starts managing a service, so journald, which runs
# from boot, would keep its old settings after the first deploy. The guard
# restarts it unless it has started since the drop-in last changed, and the
# trigger when this run changes the drop-in.
exec "journald_restart" {
  command      = "systemctl restart systemd-journald"
  unless       = <<-EOT
    started=$(systemctl show systemd-journald -p ActiveEnterTimestamp --value --timestamp=unix | tr -d @)
    test "$started" -ge "$(stat -c %Y ${file.journald.path})"
  EOT
  triggered_by = [file.journald]
  irreversible = true
}
