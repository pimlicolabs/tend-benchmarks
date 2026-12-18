# PostgreSQL 16 from Ubuntu's archive, in the cluster 16/main the package
# creates: a conf.d drop-in (restart), pg_hba.conf (reload), and a role and
# databases for the application.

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

# The whole file: the distribution's rules, then the application's.
file "pg_hba" {
  path       = "/etc/postgresql/16/main/pg_hba.conf"
  owner      = "postgres"
  group      = "postgres"
  mode       = "0640"
  content    = <<-EOT
    # TYPE  DATABASE        USER            ADDRESS                 METHOD
    local   all             postgres                                peer
    local   all             all                                     peer
    host    all             all             127.0.0.1/32            scram-sha-256
    host    all             all             ::1/128                 scram-sha-256
    local   replication     all                                     peer
    host    replication     all             127.0.0.1/32            scram-sha-256
    host    replication     all             ::1/128                 scram-sha-256

    host    appdb           app             192.168.0.0/16          scram-sha-256
  EOT
  depends_on = [apt_package.postgresql]
}

systemd_service "postgresql" {
  name           = "postgresql"
  trigger_action = "reload"
  triggers       = [file.pg_hba]
}

# The drop-in's settings take effect on a restart. Not a trigger on the
# service: it has one trigger action, and tend does not trigger it in the run
# that starts managing it, which on a new host comes after the package has
# started the server without the drop-in. So restart unless the server
# started after the drop-in last changed.
exec "postgresql_restart" {
  command      = "systemctl restart postgresql"
  unless       = "test /run/postgresql/16-main.pid -nt ${file.postgresql_conf.path}"
  triggers     = [file.postgresql_conf]
  depends_on   = [systemd_service.postgresql]
  irreversible = true
}

# psql as the postgres superuser. The password comes from the environment
# and stays off command lines; the guard logs in with it, so a changed
# password is set again. The role and the databases hold data: removed from
# the config, they are left in place.
exec "app_role" {
  command      = <<-EOT
    psql -v ON_ERROR_STOP=1 <<'SQL'
    \getenv password APP_PASSWORD
    SELECT 'CREATE ROLE app' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app') \gexec
    ALTER ROLE app LOGIN PASSWORD :'password';
    SQL
  EOT
  unless       = "PGPASSWORD=\"$APP_PASSWORD\" psql -h 127.0.0.1 -U app -d postgres -c 'SELECT 1'"
  user         = "postgres"
  env          = { APP_PASSWORD = env("BENCH_DB_PASSWORD") }
  irreversible = true
  depends_on   = [exec.postgresql_restart]
}

exec "database" {
  for_each     = toset(["appdb", "analytics"])
  command      = "createdb --owner app ${each.key}"
  unless       = "psql -tAc \"SELECT 1 FROM pg_database WHERE datname = '${each.key}'\" | grep -q 1"
  user         = "postgres"
  irreversible = true
  depends_on   = [exec.app_role]
}
