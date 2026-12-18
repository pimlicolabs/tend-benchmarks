# Kernel and resource tuning for a new server: a swap file that is active now
# and at boot, kernel parameters set in the running kernel and persisted, and
# an open-files limit for every login.
from pyinfra import host
from pyinfra.facts.files import File, FindInFile
from pyinfra.operations import files, server

SWAPFILE = "/swapfile"
SWAP_SIZE = "1G"

SYSCTL = {
    "vm.swappiness": 10,
    "net.core.somaxconn": 8192,
    "fs.file-max": 200000,
}

NOFILE = 65535

# pyinfra has no swap operation. The file is created and formatted only when
# it is missing: mkswap on a swap file in use would destroy what is swapped
# out. Only root may read it, since it will hold memory.
if not host.get_fact(File, path=SWAPFILE):
    server.shell(
        name="Create the swap file",
        commands=[
            f"fallocate -l {SWAP_SIZE} {SWAPFILE}",
            f"chmod 600 {SWAPFILE}",
            f"mkswap {SWAPFILE}",
        ],
    )

if not host.get_fact(FindInFile, path="/proc/swaps", pattern=f"^{SWAPFILE}[[:space:]]"):
    server.shell(
        name="Turn the swap file on",
        commands=[f"swapon {SWAPFILE}"],
    )

files.line(
    name="Turn the swap file on at boot",
    path="/etc/fstab",
    line=f"^{SWAPFILE}[[:space:]]",
    replace=f"{SWAPFILE} none swap sw 0 0",
)

files.template(
    name="Persist the kernel parameters",
    src="templates/sysctl.conf.j2",
    dest="/etc/sysctl.d/90-bench.conf",
    user="root",
    group="root",
    mode="644",
    sysctl=SYSCTL,
)

# Compared with the running kernel on every run, so a value changed by hand is
# set back even when the file above is unchanged.
for key, value in SYSCTL.items():
    server.sysctl(
        name=f"Set {key} in the running kernel",
        key=key,
        value=value,
    )

# pam_limits reads this at the start of every session. The * wildcard does not
# match root, which needs its own lines.
files.template(
    name="Raise the open-files limit for every user",
    src="templates/limits.conf.j2",
    dest="/etc/security/limits.d/90-bench.conf",
    user="root",
    group="root",
    mode="644",
    nofile=NOFILE,
)
