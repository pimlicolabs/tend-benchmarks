from hashlib import sha256
from io import StringIO

from pyinfra import host
from pyinfra.facts.files import Sha256File
from pyinfra.operations import files, server, systemd

ADMINS = {
    "alice": ["files/alice.pub", "files/alice-2.pub"],
    "carol": ["files/carol.pub"],
}

FORMER_ADMINS = ["bob"]

SUDO_RULE = "%admins ALL=(ALL) NOPASSWD:ALL\n"

SSHD_HARDENING = """\
PasswordAuthentication no
PermitRootLogin prohibit-password
X11Forwarding no
MaxAuthTries 5
"""


def put_validated(dest, content, mode, check):
    """files.put, but check has to accept the new file before it replaces dest."""
    changed = host.get_fact(Sha256File, path=dest) != sha256(content.encode()).hexdigest()
    if changed:
        candidate = host.get_temp_filename(dest)
        files.put(
            name=f"Upload a candidate for {dest}",
            src=StringIO(content),
            dest=candidate,
            user="root",
            group="root",
            mode=mode,
        )
        server.shell(
            name=f"Check the candidate and move it over {dest}",
            commands=[f"{check} {candidate}", f"mv {candidate} {dest}"],
        )
    files.file(
        name=f"Set the owner and mode of {dest}",
        path=dest,
        user="root",
        group="root",
        mode=mode,
    )
    return changed


server.group(
    name="Create the admins group",
    group="admins",
)

for user, public_keys in ADMINS.items():
    server.user(
        name=f"Create the admin {user}",
        user=user,
        shell="/bin/bash",
        groups=["admins"],
        create_home=True,
        public_keys=public_keys,
        delete_keys=True,
    )

for user in FORMER_ADMINS:
    # This deletes the private group but not the home.
    server.user(
        name=f"Delete the account of {user}",
        user=user,
        present=False,
    )

    files.directory(
        name=f"Delete /home/{user}",
        path=f"/home/{user}",
        present=False,
    )

put_validated(
    dest="/etc/sudoers.d/admins",
    content=SUDO_RULE,
    mode="440",
    check="visudo -cf",
)

# 10-: sshd keeps the first value it reads, and the image has drop-ins too.
dropin_changed = put_validated(
    dest="/etc/ssh/sshd_config.d/10-hardening.conf",
    content=SSHD_HARDENING,
    mode="644",
    check="/usr/sbin/sshd -t -f",
)

if dropin_changed:
    # A reload checks the config first, so a broken one leaves sshd running.
    systemd.service(
        name="Reload sshd",
        service="ssh",
        reloaded=True,
    )
