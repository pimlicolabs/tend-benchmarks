# users-ssh

## Summary

Admin access to a server: a group `admins` whose members may use sudo without
a password, user accounts in it that log in with SSH keys only, and an sshd
drop-in that hardens the daemon. Both config files are validated before they
replace anything, and sshd is reloaded (not restarted) when its drop-in
changes. v2 offboards one user (account, group and home deleted), onboards
another, gives a user a second key and relaxes one sshd setting.

Inputs, in `files/` (each file is one public key line ending in a newline;
the private halves were thrown away):

| file | key |
|---|---|
| `alice.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKpbofidWKfMvPPrtC+fn244Ugvq6qH1H/ElT6tsw912 alice@workstation` |
| `alice-2.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINvhtayXeOik66+AgH7xnd3AcRHLBrHQ2W4ss9HIKunl alice@laptop` |
| `bob.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMLBv+YYqDmmq/VqkIeRJRCBes7OUSZWAQMX0sDx2UiV bob@workstation` |
| `carol.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILdHwkgAs+e9CEKNbC9SyCKd8t5/p/XmsofIKGvlD17y carol@workstation` |

## v1

### Group `admins`

- A regular group, as `groupadd admins` makes it: GID ≥ 1000 (the number is
  not pinned).
- Its members (the fourth field of `getent group admins`) are exactly `alice`
  and `bob`, in any order.

### Users `alice` and `bob`

The same for each `<name>`:

| what | state |
|---|---|
| account | a regular account: UID ≥ 1000 (not pinned) |
| primary group | a group named `<name>`, the user private group `useradd` creates with the account |
| supplementary groups | exactly `admins`: `id -nG <name>` lists `<name>` and `admins`, nothing else |
| shell | `/bin/bash` |
| home | `/home/<name>` in the passwd entry |
| password | none: the shadow password field is `!`, as `useradd` leaves it without a password (any locked value starting with `!` or `*` is equivalent). Login is by key only |
| `/home/<name>` | directory, owner `<name>`, group `<name>`, mode `0750` |
| `/home/<name>/.ssh` | directory, owner `<name>`, group `<name>`, mode `0700` |
| `/home/<name>/.ssh/authorized_keys` | regular file, owner `<name>`, group `<name>`, mode `0600`, content exactly `files/<name>.pub` (one line, ending in a newline) |

`/home/alice/.ssh/authorized_keys` in v1, byte for byte:

```
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKpbofidWKfMvPPrtC+fn244Ugvq6qH1H/ElT6tsw912 alice@workstation
```

### Sudo rule

`/etc/sudoers.d/admins`: regular file, owner `root`, group `root`, mode
`0440`, content exactly this one line, ending in a newline:

```
%admins ALL=(ALL) NOPASSWD:ALL
```

- Validated before it is written: the new content goes to a candidate file
  that `visudo -cf <candidate>` must accept before it replaces
  `/etc/sudoers.d/admins`. An invalid candidate leaves the old file (or no
  file) in place and fails the run.
- Result: `sudo -l -U alice` (and `-U bob`) lists `(ALL) NOPASSWD: ALL`, and
  `visudo -c` accepts the whole sudoers configuration.

### sshd hardening drop-in

`/etc/ssh/sshd_config.d/10-hardening.conf`: regular file, owner `root`, group
`root`, mode `0644`, content exactly these four lines, each ending in a
newline:

```
PasswordAuthentication no
PermitRootLogin prohibit-password
X11Forwarding no
MaxAuthTries 3
```

- Validated before it is written: `/usr/sbin/sshd -t -f <candidate>` must
  accept the candidate file (the drop-in is a complete sshd config on its own,
  every other keyword at its default) before it replaces the drop-in. An
  invalid candidate leaves the old file in place and fails the run.
- Reloaded when it changes: whenever the drop-in is created or its content
  changes, `ssh.service` is reloaded (`systemctl reload ssh`: sshd re-checks
  the full config with `sshd -t`, then gets SIGHUP and re-reads it; open
  sessions survive). It is not restarted, and it is not reloaded on a run that
  leaves the drop-in unchanged.
- How ssh starts is left as the image has it: Ubuntu 24.04 socket-activates
  it, so `ssh.socket` is enabled and `ssh.service` is `disabled` (started by
  the socket) and active. The case only reloads `ssh.service`; it does not
  enable, disable, start or stop either unit.
- Result: `sshd -T` shows `passwordauthentication no`,
  `permitrootlogin without-password` (OpenSSH's name for prohibit-password),
  `x11forwarding no` and `maxauthtries 3`, and the running daemon enforces
  it: a client that offers more keys than that is disconnected after the
  third failed key.
- Precedence: `/etc/ssh/sshd_config` includes `sshd_config.d/*.conf` at its
  top, in lexical order, and sshd keeps the first value it reads for each
  keyword. `10-hardening.conf` therefore wins over the image's
  `50-cloud-init.conf`, `60-cloudimg-settings.conf` and the main file's own
  `X11Forwarding yes`. None of those files is edited.

## v2

Applied to a host in the v1 state. Every change:

1. **`bob` removed.** His account is deleted (no passwd or shadow entry), his
   private group `bob` is deleted (`userdel` does this on Ubuntu), and
   `/home/bob` is deleted with everything in it. He is no longer in `admins`.
2. **`carol` added**, exactly as alice and bob in v1: regular account,
   private group `carol`, supplementary group `admins`, `/bin/bash`, home
   `/home/carol` (0750), `.ssh` (0700), `authorized_keys` (0600) with content
   exactly `files/carol.pub`.
3. **alice gets a second key.** `/home/alice/.ssh/authorized_keys` is exactly
   `files/alice.pub` followed by `files/alice-2.pub`, byte for byte:

   ```
   ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKpbofidWKfMvPPrtC+fn244Ugvq6qH1H/ElT6tsw912 alice@workstation
   ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINvhtayXeOik66+AgH7xnd3AcRHLBrHQ2W4ss9HIKunl alice@laptop
   ```

4. **`MaxAuthTries 5`.** The drop-in's fourth line becomes `MaxAuthTries 5`
   (the other three lines are unchanged); it is validated as in v1 and ssh is
   reloaded, so `sshd -T` shows `maxauthtries 5` and the running daemon
   allows five failed keys.

Unchanged: the `admins` group (its members are now exactly `alice` and
`carol`), alice's account, and `/etc/sudoers.d/admins`.

## Drift

After v1, by hand (`drift.sh`):

1. `ClientAliveInterval 300` is appended to
   `/etc/ssh/sshd_config.d/10-hardening.conf` and ssh is reloaded, as a person
   would, so the running daemon uses the edited file.
2. `/home/alice/.ssh/authorized_keys` is deleted.

Applying v1 again restores the drop-in's exact content (validated, then ssh
reloaded, so the running daemon drops the hand-added setting) and alice's
`authorized_keys` (content, owner, group, mode).

## Notes

- **The `bench` user** is how every tool and the harness connect: key login,
  passwordless sudo from `/etc/sudoers.d/90-cloud-init-users`. Never change
  `bench`, its keys, or any other file under `/etc/sudoers.d` or
  `/etc/ssh`; the hardening keeps public-key login, so `bench` keeps working
  at every point, including in the middle of a run. Accounts the config never
  managed are left alone: no tool removes users other than `bob`.
- **Order.** `admins` exists before users are added to it. The sudo rule
  only grants rights, so its order relative to the accounts does not matter.
- **Validation is not observable afterwards.** `verify.sh` cannot see whether
  a file was validated before it was written; that is judged by reading each
  implementation, which must validate the candidate content with the tool's
  own mechanism, or, where the tool has none, write a candidate, check it and
  only then move it into place.
- **Reload, not restart.** `verify.sh` tells them apart: sshd logs
  `Received SIGHUP; restarting.` to the journal of `ssh.service` when it is
  reloaded, and that line must be newer than the drop-in's last modification.
  A restart writes no such line. The daemon's live `MaxAuthTries` is also
  probed from the host itself: an ssh client on `127.0.0.1` offers eight
  throwaway keys as a non-existent user and counts how many sshd lets it try.
- **Equivalent forms `verify.sh` accepts:** any order of the members of
  `admins`; a shadow password field starting with `!` or `*`; `sshd -T`
  printing `without-password` or `prohibit-password`. File contents are
  compared byte for byte.
- **Out of scope:** UID and GID numbers; the GECOS field; skeleton files in
  homes (`useradd -m` copies `/etc/skel`, a tool that creates the directory
  itself does not: both are fine); bob's mail spool and processes (he has
  neither); root's own `authorized_keys`; every sshd keyword not in the
  drop-in; password policies.
