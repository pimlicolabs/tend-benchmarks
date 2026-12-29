file_block "internal_hosts" {
  path    = "/etc/hosts"
  marker  = "# {mark} internal hosts"
  content = <<-EOT
    10.0.0.10 db.internal
    10.0.0.11 cache.internal
  EOT
}

file_line "app_env" {
  path   = "/etc/environment"
  line   = "APP_ENV=production"
  regexp = "^APP_ENV="
}

file_line "umask" {
  path   = "/etc/login.defs"
  line   = "UMASK 027"
  regexp = "^UMASK\\s"
}
