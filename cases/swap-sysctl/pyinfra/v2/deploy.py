from pyinfra import host
from pyinfra.facts.files import File, FindInFile
from pyinfra.operations import files, server

SWAPFILE = "/swapfile"
SWAP_SIZE = "1G"

SYSCTL = {
    "vm.swappiness": 20,
    "net.core.somaxconn": 16384,
    "fs.file-max": 200000,
}

NOFILE = 131072

# pyinfra has no swap operation. Only when the file is missing: mkswap on swap
# in use would destroy what is swapped out.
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

for key, value in SYSCTL.items():
    server.sysctl(
        name=f"Set {key} in the running kernel",
        key=key,
        value=value,
    )

# root has lines of its own: the * wildcard does not match it.
files.template(
    name="Raise the open-files limit for every user",
    src="templates/limits.conf.j2",
    dest="/etc/security/limits.d/90-bench.conf",
    user="root",
    group="root",
    mode="644",
    nofile=NOFILE,
)
