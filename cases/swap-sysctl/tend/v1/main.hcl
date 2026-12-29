# A 1 GiB swap file, active now and at boot.

swap_file "swap" {
  path = "/swapfile"
  size = "1G"
}

# Kernel parameters, persisted in a sysctl.d file that systemd-sysctl loads
# at boot. tend's sysctl resource writes a file of its own per parameter, not
# this one, so each parameter is also set in the running kernel by a guarded
# `sysctl -w`: a value changed by hand is set back by the next apply.

locals {
  sysctl = {
    "vm.swappiness"      = 10
    "net.core.somaxconn" = 8192
    "fs.file-max"        = 200000
  }
}

file "sysctl" {
  path    = "/etc/sysctl.d/90-bench.conf"
  content = join("", [for key, value in local.sysctl : "${key} = ${value}\n"])
}

# The kernel's previous value is not known: a parameter that leaves the
# config keeps its live value until the next boot.
exec "sysctl" {
  for_each     = local.sysctl
  command      = "sysctl -w ${each.key}=${each.value}"
  unless       = "test \"$(sysctl -n ${each.key})\" = ${each.value}"
  irreversible = true
}

# The open-files limit for every login, read by pam_limits when a session
# starts. The `*` wildcard does not match root, which needs its own lines.

locals {
  nofile = 65535
}

file "limits" {
  path    = "/etc/security/limits.d/90-bench.conf"
  content = <<-EOT
    * soft nofile ${local.nofile}
    * hard nofile ${local.nofile}
    root soft nofile ${local.nofile}
    root hard nofile ${local.nofile}
  EOT
}
