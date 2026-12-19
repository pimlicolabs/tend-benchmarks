"""Target hosts: fresh Ubuntu droplets with a `bench` user that has
passwordless sudo. All three tools connect as bench@<ip> and escalate with
sudo, as they would on a real server.

Prepared state, identical for every tool and every run:
  - cloud-init has finished, successfully;
  - background jobs that run apt or burn CPU are stopped (apt's daily timers,
    unattended-upgrades, the droplet agent's updater, update-notifier,
    fwupd, man-db), so none holds the dpkg lock or competes for CPU while a
    tool is timed;
  - the package lists are fresh, but apt's update stamp is two hours old: as
    on a server last updated a while ago, every tool that refreshes the lists
    when they are older than an hour (Ansible's cache_valid_time, pyinfra's
    cache_time) does so once in its first deploy, as tend does.
"""
import time

from . import do, ssh
from .paths import KEY, config

USER = "bench"

PREP = r"""
set -eu
# exit 2 is "done, with recoverable errors" (warnings); 1 is a failure
cloud-init status --wait >/dev/null || [ $? -eq 2 ]
for t in apt-daily.timer apt-daily-upgrade.timer droplet-agent-update.timer \
         update-notifier-download.timer update-notifier-motd.timer fwupd-refresh.timer \
         man-db.timer motd-news.timer; do
  systemctl disable --now "$t" >/dev/null 2>&1 || true
done
systemctl stop apt-daily.service apt-daily-upgrade.service unattended-upgrades.service >/dev/null 2>&1 || true
for _ in $(seq 120); do
  pgrep -x apt-get >/dev/null || pgrep -x apt >/dev/null || pgrep -x dpkg >/dev/null || \
    pgrep -f unattended-upgrade$ >/dev/null || break
  sleep 2
done
DEBIAN_FRONTEND=noninteractive apt-get update -q >/dev/null
mkdir -p /var/lib/apt/periodic
touch -d '2 hours ago' /var/lib/apt/periodic/update-success-stamp /var/lib/apt/lists
touch /var/lib/bench-ready
"""


def user_data():
    ssh.ensure_local_key()
    with open(KEY + ".pub") as f:
        pub = f.read().strip()
    return f"""#cloud-config
users:
  - name: {USER}
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    lock_passwd: true
    ssh_authorized_keys:
      - {pub}
"""


def dest(ip):
    return f"{USER}@{ip}"


def prepare(ip):
    """Wait for a (re)built target and bring it to the prepared state."""
    ssh.wait_ssh(dest(ip))
    ssh.ssh(dest(ip), "sudo bash -s", input=PREP, timeout=900)


def create(name, tag=do.TAG):
    d = do.find(name, tag)
    if d is None:
        d = do.create(name, config()["target_size"], tag=tag, user_data=user_data())
    # the address can lag behind "active", and an existing droplet may still be booting
    for _ in range(60):
        if d and d["ip"]:
            break
        time.sleep(5)
        d = do.find(name, tag)
    prepare(d["ip"])
    return d


def reset(droplet):
    """Rebuild from the fresh image and prepare. Keeps the address."""
    do.rebuild(droplet["id"])
    time.sleep(5)
    prepare(droplet["ip"])
