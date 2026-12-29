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

# APP_ENV for login sessions, from /etc/environment (read by pam_env as
# KEY=VALUE lines, not by a shell). The file's PATH line is Ubuntu's and stays
# as it is.

file_line "app_env" {
  path   = "/etc/environment"
  line   = "APP_ENV=production"
  regexp = "^APP_ENV="
}

# Default umask of login sessions: pam_umask reads UMASK from
# /etc/login.defs. The setting is changed in place, so the rest of the
# login package's conffile stays the package's.

file_line "umask" {
  path   = "/etc/login.defs"
  line   = "UMASK 027"
  regexp = "^UMASK\\s"
}
