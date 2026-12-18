# Default umask of login sessions: pam_umask reads UMASK from
# /etc/login.defs. The setting is changed in place, so the rest of the
# login package's conffile stays the package's.

exec "umask" {
  command = "sed -i 's/^UMASK[[:space:]].*/UMASK 027/' /etc/login.defs"
  unless  = "grep -qx 'UMASK 027' /etc/login.defs"
  # Back to the distribution's line.
  undo = "sed -i 's/^UMASK 027$/UMASK\t\t022/' /etc/login.defs"
}
