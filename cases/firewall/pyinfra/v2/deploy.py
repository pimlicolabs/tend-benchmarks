from pyinfra import host
from pyinfra.facts.files import FileContents
from pyinfra.facts.server import Command
from pyinfra.operations import apt, server

# pyinfra has no ufw operation. These are arguments of `ufw default`, and the
# line that each saves in /etc/default/ufw.
DEFAULTS = {
    "deny incoming": 'DEFAULT_INPUT_POLICY="DROP"',
    "allow outgoing": 'DEFAULT_OUTPUT_POLICY="ACCEPT"',
}

# Written as `ufw show added` lists them.
RULES = [
    "allow 22/tcp",
    "allow 443/tcp",
    "allow from 10.0.0.0/8 to any port 8443 proto tcp",
]

REMOVED_RULES = [
    "allow 80/tcp",
]

apt.packages(
    name="Install ufw",
    packages=["ufw"],
)

ufw_defaults = host.get_fact(FileContents, path="/etc/default/ufw") or []
for args, line in DEFAULTS.items():
    if line not in ufw_defaults:
        server.shell(
            name=f"ufw default {args}",
            commands=[f"ufw default {args}"],
        )

added_rules = host.get_fact(Command, "ufw show added").splitlines()
for rule in RULES:
    if f"ufw {rule}" not in added_rules:
        server.shell(
            name=f"ufw {rule}",
            commands=[f"ufw {rule}"],
        )

for rule in REMOVED_RULES:
    if f"ufw {rule}" in added_rules:
        server.shell(
            name=f"ufw delete {rule}",
            commands=[f"ufw delete {rule}"],
        )

# Last: turned on before the ssh rule, ufw would refuse new ssh connections.
if not host.get_fact(Command, "ufw status").startswith("Status: active"):
    server.shell(
        name="Enable ufw now and at boot",
        commands=["ufw --force enable"],
    )
