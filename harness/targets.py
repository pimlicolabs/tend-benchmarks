"""Target hosts: fresh Ubuntu droplets with a `bench` user that has
passwordless sudo. All three tools connect as bench@<ip> and escalate with
sudo, as they would on a real server.

Prepared state, identical for every tool and every run:
  - cloud-init has finished;
  - apt's daily timers and unattended-upgrades are stopped, so no background
    apt run holds the dpkg lock or competes for CPU while a tool is timed;
  - the package lists are fresh (apt-get update has run).
"""
import time

from . import do, ssh
from .paths import KEY, config

USER = "bench"

PREP = r"""
set -eu
cloud-init status --wait >/dev/null || true
systemctl disable --now apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1 || true
systemctl stop apt-daily.service apt-daily-upgrade.service unattended-upgrades.service >/dev/null 2>&1 || true
for _ in $(seq 120); do
  pgrep -x apt-get >/dev/null || pgrep -x apt >/dev/null || pgrep -x dpkg >/dev/null || \
    pgrep -f unattended-upgrade$ >/dev/null || break
  sleep 2
done
DEBIAN_FRONTEND=noninteractive apt-get update -q >/dev/null
touch /var/lib/bench-ready
"""


def user_data():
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
        # the address can lag behind "active"
        for _ in range(30):
            if d["ip"]:
                break
            time.sleep(3)
            d = do.find(name, tag)
    prepare(d["ip"])
    return d


def reset(droplet):
    """Rebuild from the fresh image and prepare. Keeps the address."""
    do.rebuild(droplet["id"])
    time.sleep(5)
    prepare(droplet["ip"])
