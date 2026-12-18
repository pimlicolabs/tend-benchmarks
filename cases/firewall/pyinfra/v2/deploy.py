# Host firewall with ufw: incoming traffic denied except the ports below,
# outgoing allowed. pyinfra has no ufw operation, so each setting is a ufw
# command, run only when ufw's current state differs from what is declared.
from pyinfra import host
from pyinfra.facts.files import FileContents
from pyinfra.facts.server import Command
from pyinfra.operations import apt, server

# Arguments of `ufw default`, and the line each saves in /etc/default/ufw.
DEFAULTS = {
    "deny incoming": 'DEFAULT_INPUT_POLICY="DROP"',
    "allow outgoing": 'DEFAULT_OUTPUT_POLICY="ACCEPT"',
}

# Arguments of `ufw`, written as `ufw show added` lists them.
RULES = [
    "allow 22/tcp",
    "allow 443/tcp",
    "allow from 10.0.0.0/8 to any port 8443 proto tcp",
]

# Rules an earlier version added: ufw keeps them until they are deleted.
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

# Enabled once the rules are in: incoming is denied by default, so enabling
# before the ssh rule exists would refuse every new ssh connection.
if not host.get_fact(Command, "ufw status").startswith("Status: active"):
    server.shell(
        name="Enable ufw now and at boot",
        commands=["ufw --force enable"],
    )
