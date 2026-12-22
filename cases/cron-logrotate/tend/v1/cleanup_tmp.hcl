# Files in /tmp untouched for a week are deleted every hour.

cron_job "cleanup_tmp" {
  name     = "cleanup-tmp"
  user     = "root"
  schedule = "@hourly"
  command  = "find /tmp -xdev -type f -mtime +7 -delete"
}
