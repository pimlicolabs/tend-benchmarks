from pyinfra.operations import crontab, files

files.put(
    name="Install the backup script",
    src="files/backup-etc",
    dest="/usr/local/bin/backup-etc",
    user="root",
    group="root",
    mode="755",
)

# No cron_name: removing a named job leaves its marker behind, which pyinfra
# then takes for the name of the job below it.
crontab.crontab(
    name="Back up /etc every night",
    command="/usr/local/bin/backup-etc",
    user="root",
    minute=15,
    hour=3,
)

crontab.crontab(
    name="Remove the hourly /tmp cleanup",
    command="find /tmp -xdev -type f -mtime +7 -delete",
    user="root",
    present=False,
)

files.directory(
    name="Create the application's log directory",
    path="/var/log/bench-app",
    user="www-data",
    group="adm",
    mode="750",
)

files.template(
    name="Rotate the application's logs",
    src="templates/bench-app.logrotate.j2",
    dest="/etc/logrotate.d/bench-app",
    user="root",
    group="root",
    mode="644",
    rotate=30,
)
