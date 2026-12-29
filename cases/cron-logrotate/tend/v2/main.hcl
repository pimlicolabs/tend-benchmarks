file "backup_etc" {
  path    = "/usr/local/bin/backup-etc"
  mode    = "0755"
  content = file("files/backup-etc")
}

cron_job "backup_etc" {
  name     = "backup-etc"
  user     = "root"
  schedule = "15 3 * * *"
  command  = file.backup_etc.path
}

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
        rotate 30
        compress
        missingok
        notifempty
        create 0640 www-data adm
    }
  EOT
}
