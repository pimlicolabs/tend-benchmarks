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
  depends_on = apt_package.postgresql
}

# The application's rule, after the distribution's.
file_line "pg_hba" {
  path       = "/etc/postgresql/16/main/pg_hba.conf"
  line       = "host appdb app 192.168.0.0/16 scram-sha-256"
  regexp     = "^host\\s+appdb\\s+app\\s"
  depends_on = apt_package.postgresql
}

# The drop-in's settings take effect only when the server starts.
systemd_service "postgresql" {
  name         = "postgresql"
  restarted_by = file.postgresql_conf
  reloaded_by  = file_line.pg_hba
}

postgres_role "app" {
  name       = "app"
  password   = env("BENCH_DB_PASSWORD")
  depends_on = systemd_service.postgresql
}

postgres_database "app" {
  for_each = toset(["appdb", "analytics"])
  name     = each.key
  owner    = postgres_role.app.name
}
