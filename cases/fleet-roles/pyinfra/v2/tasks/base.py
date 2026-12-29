from hashlib import sha256
from io import StringIO

from pyinfra import host, inventory
from pyinfra.facts.files import Sha256File
from pyinfra.operations import files, server

SUDOERS = "/etc/sudoers.d/ops"
SUDO_RULE = "%ops ALL=(ALL) NOPASSWD:ALL\n"

server.group(
    name="Create the ops group",
    group="ops",
)

for user in host.data.ops_users:
    server.user(
        name=f"Create the user {user}",
        user=user,
        shell="/bin/bash",
        groups=["ops"],
        create_home=True,
        public_keys=[f"files/{user}.pub"],
        delete_keys=True,
    )

# files.put cannot validate, so visudo checks a copy before it replaces the rule.
if host.get_fact(Sha256File, path=SUDOERS) != sha256(SUDO_RULE.encode()).hexdigest():
    candidate = host.get_temp_filename(SUDOERS)
    files.put(
        name="Upload a candidate for the sudo rule",
        src=StringIO(SUDO_RULE),
        dest=candidate,
        user="root",
        group="root",
        mode="440",
    )
    server.shell(
        name="Check the sudo rule and move it into place",
        commands=[f"visudo -cf {candidate}", f"mv {candidate} {SUDOERS}"],
    )

files.file(
    name="Set the owner and mode of the sudo rule",
    path=SUDOERS,
    user="root",
    group="root",
    mode="440",
)

files.template(
    name="Render the message of the day",
    src="templates/motd.j2",
    dest="/etc/motd",
    user="root",
    group="root",
    mode="644",
)

files.block(
    name="List the fleet in /etc/hosts",
    path="/etc/hosts",
    content=[f"{member.data.ssh_hostname} {member.name}" for member in inventory],
)
