# The open-files limit for every login, read by pam_limits when a session
# starts. The `*` wildcard does not match root, which needs its own lines.

locals {
  nofile = 131072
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
