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
