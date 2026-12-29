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

# Files in /tmp untouched for a week are deleted every hour.

cron_job "cleanup_tmp" {
  name     = "cleanup-tmp"
  user     = "root"
  schedule = "@hourly"
  command  = "find /tmp -xdev -type f -mtime +7 -delete"
}

# The application's log directory and its rotation policy, which logrotate
# reads each time logrotate.timer runs it.

# Logs are kept if the directory leaves the config.
directory "bench_app_logs" {
  path  = "/var/log/bench-app"
  owner = "www-data"
  group = "adm"
  mode  = "0750"
  lifecycle {
    on_remove = "forget"
  }
}

file "bench_app_logrotate" {
  path    = "/etc/logrotate.d/bench-app"
  content = <<-EOT
    ${directory.bench_app_logs.path}/*.log {
        daily
        rotate 14
        compress
        missingok
        notifempty
        create 0640 www-data adm
    }
  EOT
}
