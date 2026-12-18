# A nightly archive of /etc; the script keeps the newest 7.

file "backup_etc" {
  path    = "/usr/local/bin/backup-etc"
  mode    = "0755"
  content = file("files/backup-etc")
}

# tend has no cron resource: each job is a file in /etc/cron.d, which cron
# re-reads when it changes. No dot in the name, or cron ignores the file.
file "backup_etc_cron" {
  path    = "/etc/cron.d/backup-etc"
  content = "30 2 * * * root ${file.backup_etc.path}\n"
}
