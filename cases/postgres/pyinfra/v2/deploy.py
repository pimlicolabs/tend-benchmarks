# PostgreSQL 16 from Ubuntu's archive, in the cluster 16/main the package
# creates: a conf.d drop-in (restart), a pg_hba.conf rule (reload), and a role
# and databases for the application.
import os

from pyinfra.operations import apt, files, postgres, systemd
from pyinfra.operations.util import any_changed

apt.packages(
    name="Install PostgreSQL",
    packages=["postgresql"],
    update=True,
    cache_time=3600,
)

settings = files.template(
    name="Set the server's start-time settings",
    src="templates/90-bench.conf.j2",
    dest="/etc/postgresql/16/main/conf.d/90-bench.conf",
    user="postgres",
    group="postgres",
    mode="644",
    max_connections=80,
)

old_hba_rule = files.line(
    name="Remove app's rule for 10.0.0.0/8",
    path="/etc/postgresql/16/main/pg_hba.conf",
    line="^host appdb app 10.0.0.0/8 scram-sha-256$",
    present=False,
)

hba_rule = files.line(
    name="Let app reach appdb from 192.168.0.0/16",
    path="/etc/postgresql/16/main/pg_hba.conf",
    line="^host appdb app 192.168.0.0/16 scram-sha-256$",
)

# running=True is the default: a stopped server is started onto the new
# settings rather than restarted.
systemd.service(
    name="Restart PostgreSQL for the new settings",
    service="postgresql",
    restarted=True,
    _if=settings.did_change,
)

systemd.service(
    name="Reload PostgreSQL for the new pg_hba.conf",
    service="postgresql",
    reloaded=True,
    _if=any_changed(old_hba_rule, hba_rule),
)

systemd.service(
    name="Start PostgreSQL and enable it at boot",
    service="postgresql",
    running=True,
    enabled=True,
)

# Over the local socket as the postgres superuser (peer authentication).
# pyinfra cannot compare a stored password, so it sets it on every run.
postgres.role(
    name="Create the application role",
    role="app",
    password=os.environ["BENCH_DB_PASSWORD"],
    _sudo_user="postgres",
)

for database in ["appdb", "analytics"]:
    postgres.database(
        name=f"Create the {database} database",
        database=database,
        owner="app",
        _sudo_user="postgres",
    )
