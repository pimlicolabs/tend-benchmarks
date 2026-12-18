# A nightly backup of /etc and an hourly /tmp cleanup run by cron, and the
# application's log directory with its logrotate policy.
from pyinfra.operations import crontab, files

files.put(
    name="Install the backup script",
    src="files/backup-etc",
    dest="/usr/local/bin/backup-etc",
    user="root",
    group="root",
    mode="755",
)

# Jobs go in root's crontab, each found by its command. No cron_name: removing
# a named job leaves its "# pyinfra-name=" marker behind, and pyinfra then
# takes the marker for the name of the job below it.
crontab.crontab(
    name="Back up /etc every night",
    command="/usr/local/bin/backup-etc",
    user="root",
    minute=30,
    hour=2,
)

crontab.crontab(
    name="Delete files untouched for a week from /tmp every hour",
    command="find /tmp -xdev -type f -mtime +7 -delete",
    user="root",
    special_time="@hourly",
)

files.directory(
    name="Create the application's log directory",
    path="/var/log/bench-app",
    user="www-data",
    group="adm",
    mode="750",
)

# logrotate has no daemon: logrotate.timer reads the policy on each run.
files.template(
    name="Rotate the application's logs",
    src="templates/bench-app.logrotate.j2",
    dest="/etc/logrotate.d/bench-app",
    user="root",
    group="root",
    mode="644",
    rotate=14,
)
