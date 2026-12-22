# Internal service names in /etc/hosts: a marked block at the end of the
# file. The rest of the file is cloud-init's and stays as it is.

file_block "internal_hosts" {
  path    = "/etc/hosts"
  marker  = "# {mark} internal hosts"
  content = <<-EOT
    10.0.0.10 db.internal
    10.0.0.11 cache.internal
  EOT
}
