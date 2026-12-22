# Default umask of login sessions: pam_umask reads UMASK from
# /etc/login.defs. The setting is changed in place, so the rest of the
# login package's conffile stays the package's.

file_line "umask" {
  path   = "/etc/login.defs"
  line   = "UMASK 027"
  regexp = "^UMASK\\s"
}
