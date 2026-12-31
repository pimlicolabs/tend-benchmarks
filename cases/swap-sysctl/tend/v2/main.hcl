swap_file "swap" {
  path = "/swapfile"
  size = "1G"
}

locals {
  sysctl = {
    "vm.swappiness"      = 20
    "net.core.somaxconn" = 16384
    "fs.file-max"        = 200000
  }
}

file "sysctl" {
  path    = "/etc/sysctl.d/90-bench.conf"
  content = join("", [for key, value in local.sysctl : "${key} = ${value}\n"])
}

# tend's sysctl resource would write a file of its own per parameter, not
# 90-bench.conf.
exec "sysctl" {
  for_each     = local.sysctl
  command      = "sysctl -w ${each.key}=${each.value}"
  unless       = "test \"$(sysctl -n ${each.key})\" = ${each.value}"
  irreversible = true
}

locals {
  nofile = 131072
}

# The * wildcard does not match root.
file "limits" {
  path    = "/etc/security/limits.d/90-bench.conf"
  content = <<-EOT
    * soft nofile ${local.nofile}
    * hard nofile ${local.nofile}
    root soft nofile ${local.nofile}
    root hard nofile ${local.nofile}
  EOT
}
