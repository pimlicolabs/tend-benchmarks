# Admin access: the group admins may sudo without a password, its members log
# in with SSH keys only, and an sshd drop-in hardens the daemon. Both config
# files are checked before they replace anything, and sshd is reloaded when its
# drop-in changes.
from hashlib import sha256
from io import StringIO

from pyinfra import host
from pyinfra.facts.files import Sha256File
from pyinfra.operations import files, server, systemd

# Each admin's public keys, from files/, in authorized_keys order.
ADMINS = {
    "alice": ["files/alice.pub", "files/alice-2.pub"],
    "carol": ["files/carol.pub"],
}

# Offboarded: their accounts, private groups and homes are deleted.
FORMER_ADMINS = ["bob"]

SUDO_RULE = "%admins ALL=(ALL) NOPASSWD:ALL\n"

SSHD_HARDENING = """\
PasswordAuthentication no
PermitRootLogin prohibit-password
X11Forwarding no
MaxAuthTries 5
"""


def put_validated(dest, content, mode, check):
    """files.put has no validation step. When dest's content is out of date,
    the new content is uploaded as a candidate in the temp directory, and only
    once `check <candidate>` accepts it is the candidate moved over dest: a
    rejected one fails the run and leaves dest as it was. Returns whether
    dest changes."""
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

# useradd gives each account its private group and no password; with
# create_home, a home from /etc/skel, 0750 as Ubuntu's login.defs sets.
# delete_keys: authorized_keys holds exactly these keys, in this order.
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
    # server.user runs userdel, which deletes the private group but not the home.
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

# The drop-in sorts before the image's own, and sshd keeps the first value it
# reads for each keyword. Key logins keep working, so no one is locked out.
dropin_changed = put_validated(
    dest="/etc/ssh/sshd_config.d/10-hardening.conf",
    content=SSHD_HARDENING,
    mode="644",
    check="/usr/sbin/sshd -t -f",
)

if dropin_changed:
    # Reload, not restart: sshd checks the whole config first, and open
    # sessions survive. Ubuntu socket-activates ssh; the daemon serving this
    # connection is ssh.service.
    systemd.service(
        name="Reload sshd",
        service="ssh",
        reloaded=True,
    )
