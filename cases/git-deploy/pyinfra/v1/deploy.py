# Spoon-Knife deployed straight from its git repository: a checkout owned by
# the app user that follows main, a build run as that user whenever the
# checked-out commit changes, and a service restarted after every build and
# every change to its unit.
from pyinfra import host
from pyinfra.facts.files import File
from pyinfra.operations import apt, files, git, server, systemd
from pyinfra.operations.util import any_changed

REPO = "https://github.com/octocat/Spoon-Knife"
BRANCH = "main"
PORT = 8000

apt.packages(
    name="Install git",
    packages=["git"],
)

server.group(
    name="Create the app group",
    group="app",
    system=True,
)

# The home is the checkout, created below with its mode.
server.user(
    name="Create the app user",
    user="app",
    group="app",
    system=True,
    home="/srv/app",
    shell="/usr/sbin/nologin",
    ensure_home=False,
)

files.directory(
    name="Create the app directory",
    path="/srv/app",
    user="app",
    group="app",
    mode="755",
)

# As app, so that the checkout belongs to it. Every run asks the remote for
# the branch's newest commit and pulls when the checkout is behind.
checkout = git.repo(
    name=f"Check out {BRANCH}",
    src=REPO,
    dest="/srv/app",
    branch=BRANCH,
    _sudo_user="app",
)

revision = host.get_fact(File, path="/srv/app/REVISION")

# Stands in for a real build such as npm ci && npm run build. sudo gives app
# its own umask, 002 under Ubuntu's user private groups.
build = server.shell(
    name="Build the app",
    commands=["umask 022 && git rev-parse HEAD > REVISION"],
    _chdir="/srv/app",
    _sudo_user="app",
    _if=lambda: checkout.did_change() or not revision,
)

unit = files.template(
    name="Write the spoon unit",
    src="templates/spoon.service.j2",
    dest="/etc/systemd/system/spoon.service",
    user="root",
    group="root",
    mode="644",
    port=PORT,
)

systemd.daemon_reload(
    name="Reload systemd's units",
    _if=unit.did_change,
)

# http.server has no reload. running=True is the default: a stopped service
# is started instead.
systemd.service(
    name="Restart spoon",
    service="spoon",
    restarted=True,
    _if=any_changed(build, unit),
)

systemd.service(
    name="Start spoon and enable it at boot",
    service="spoon",
    running=True,
    enabled=True,
)
