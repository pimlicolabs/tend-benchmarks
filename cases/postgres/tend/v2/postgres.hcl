# PostgreSQL 16 from Ubuntu's archive, in the cluster 16/main the package
# creates: a conf.d drop-in (restart), pg_hba.conf (reload), and a role and
# databases for the application.

provider "postgres" {}

apt_package "postgresql" {
  name = "postgresql"
}

file "postgresql_conf" {
  path       = "/etc/postgresql/16/main/conf.d/90-bench.conf"
  owner      = "postgres"
  group      = "postgres"
  content    = <<-EOT
    listen_addresses = '*'
    max_connections = 80
  EOT
  depends_on = [apt_package.postgresql]
}

# The application's rule, after the distribution's.
file_line "pg_hba" {
  path       = "/etc/postgresql/16/main/pg_hba.conf"
  line       = "host appdb app 192.168.0.0/16 scram-sha-256"
  regexp     = "^host\\s+appdb\\s+app\\s"
  depends_on = [apt_package.postgresql]
}

systemd_service "postgresql" {
  name           = "postgresql"
  trigger_action = "reload"
  triggered_by   = [file_line.pg_hba]
}

# The drop-in's settings take effect on a restart. Not a trigger on the
# service: it has one trigger action, and tend does not trigger it in the run
# that starts managing it, which on a new host comes after the package has
# started the server without the drop-in. So restart unless the server
# started after the drop-in last changed.
exec "postgresql_restart" {
  command      = "systemctl restart postgresql"
  unless       = "test /run/postgresql/16-main.pid -nt ${file.postgresql_conf.path}"
  triggered_by = [file.postgresql_conf]
  depends_on   = [systemd_service.postgresql]
  irreversible = true
}

postgres_role "app" {
  name       = "app"
  password   = env("BENCH_DB_PASSWORD")
  depends_on = [exec.postgresql_restart]
}

# The databases hold data: removed from the config, they are left in place.
exec "database" {
  for_each     = toset(["appdb", "analytics"])
  command      = "createdb --owner ${postgres_role.app.name} ${each.key}"
  unless       = "psql -tAc \"SELECT 1 FROM pg_database WHERE datname = '${each.key}'\" | grep -q 1"
  user         = "postgres"
  irreversible = true
}
