# The first things done to a new server: the timezone, a few packages, a
# message of the day, and a cap on the journal's disk usage.
from io import StringIO

from pyinfra import host
from pyinfra.facts.server import Command, Hostname
from pyinfra.operations import apt, files, server, systemd

TIMEZONE = "UTC"
ROLE = "api"

# timedatectl sets the /etc/localtime link; Ubuntu also keeps the zone's name
# in /etc/timezone, which timedatectl leaves alone.
# server.timezone resolves /etc/localtime through every link, and tzdata ships
# UTC as a link to Etc/UTC, so it would set UTC again on every run: ask
# systemd for the zone instead.
if host.get_fact(Command, "timedatectl show -p Timezone --value") != TIMEZONE:
    server.timezone(
        name="Set the timezone",
        timezone=TIMEZONE,
    )

files.put(
    name="Keep /etc/timezone in step",
    src=StringIO(f"{TIMEZONE}\n"),
    dest="/etc/timezone",
    user="root",
    group="root",
    mode="644",
)

apt.packages(
    name="Install base packages",
    packages=["unzip", "zip", "acl", "fail2ban"],
    update=True,
    cache_time=3600,
)

apt.packages(
    name="Uninstall iotop",
    packages=["iotop"],
    present=False,
)

systemd.service(
    name="Start fail2ban and enable it at boot",
    service="fail2ban",
    running=True,
    enabled=True,
)

files.template(
    name="Write the message of the day",
    src="templates/motd.j2",
    dest="/etc/motd",
    user="root",
    group="root",
    mode="644",
    hostname=host.get_fact(Hostname),
    role=ROLE,
)

files.directory(
    name="Create the journald drop-in directory",
    path="/etc/systemd/journald.conf.d",
    user="root",
    group="root",
    mode="755",
)

journald_dropin = files.put(
    name="Cap the journal's disk usage",
    src=StringIO("[Journal]\nSystemMaxUse=500M\n"),
    dest="/etc/systemd/journald.conf.d/50-bench.conf",
    user="root",
    group="root",
    mode="644",
)

# journald has no reload: a changed drop-in takes a restart.
systemd.service(
    name="Restart journald",
    service="systemd-journald",
    restarted=True,
    _if=journald_dropin.did_change,
)
