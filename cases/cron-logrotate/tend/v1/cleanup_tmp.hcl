# Files in /tmp untouched for a week are deleted every hour.

file "cleanup_tmp_cron" {
  path    = "/etc/cron.d/cleanup-tmp"
  content = "@hourly root find /tmp -xdev -type f -mtime +7 -delete\n"
}
