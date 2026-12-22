# A nightly archive of /etc; the script keeps the newest 7.

file "backup_etc" {
  path    = "/usr/local/bin/backup-etc"
  mode    = "0755"
  content = file("files/backup-etc")
}

cron_job "backup_etc" {
  name     = "backup-etc"
  user     = "root"
  schedule = "30 2 * * *"
  command  = file.backup_etc.path
}
