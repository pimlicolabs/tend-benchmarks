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
        rotate 30
        compress
        missingok
        notifempty
        create 0640 www-data adm
    }
  EOT
}
