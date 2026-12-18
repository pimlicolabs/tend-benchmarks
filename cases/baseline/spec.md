# baseline

## Summary

The first things done to a new Ubuntu 24.04 server: set the timezone, install
a few packages, write a message of the day from a template that uses a fact
of the host (its hostname) and a value of the config (its role), and add a
journald drop-in, restarting `systemd-journald` when the drop-in changes.
v2 changes the timezone, the role and the journald limit, uninstalls one
package and adds fail2ban.

Everything below runs as root on the target. "root:root 0644" means owner
root, group root, mode 0644. File contents are given exactly, between the
fences: every line ends with a newline (`\n`, no `\r`), including the last,
and there are no other blank lines or trailing spaces.

## v1

### Timezone `Europe/Berlin`

- `/etc/localtime` is a symbolic link to `/usr/share/zoneinfo/Europe/Berlin`.
  The absolute target is what `timedatectl set-timezone` writes; the relative
  target `../usr/share/zoneinfo/Europe/Berlin` is accepted too. A copy of the
  zoneinfo file (a regular file) is not.
- `/etc/timezone` (regular file, root:root 0644) contains:

  ```
  Europe/Berlin
  ```

  Ubuntu keeps the zone name in this file next to the link, and
  `dpkg-reconfigure tzdata` writes both; `timedatectl` on Ubuntu 24.04
  updates only the link, so the config must keep this file right as well.
- `timedatectl show -p Timezone --value` prints `Europe/Berlin`.

### Packages

`unzip`, `zip`, `iotop` and `acl` are installed (dpkg status `installed`)
from the Ubuntu archive with apt. None of them is installed on the fresh
image. Any version the archive offers is fine.

### `/etc/motd`

A regular file (not a symlink), root:root 0644, rendered from a template:

```
Welcome to <hostname>.
Role: web
This host is managed by configuration management. Local changes will be overwritten.
```

- `<hostname>` is the host's own hostname, read by the tool from the host as
  a fact at apply time (never written into the config): what `uname -n` and
  `hostname` print. On the dev droplet `spec-baseline` the first line renders
  as `Welcome to tb-dev-spec-baseline.`.
- `web` is the role: a value set in the config (a variable passed to the
  template), not literal text of the template. v2 changes only this value.

### journald drop-in

- Directory `/etc/systemd/journald.conf.d`, root:root 0755 (it does not exist
  on the fresh image).
- File `/etc/systemd/journald.conf.d/50-bench.conf`, root:root 0644:

  ```
  [Journal]
  SystemMaxUse=200M
  ```

- `systemd-journald` is **restarted** when this file is created or its
  content changes, after the file is written, and not otherwise (a no-op
  apply restarts nothing). journald in systemd 255 has no reload, so it is a
  restart. Observable: the unit's `ActiveEnterTimestamp` is later than the
  file's modification time, and `systemd-journald` is active.

## v2

The v1 config edited. Applied to a host in the v1 state, it must leave:

- **Timezone `UTC`**: `/etc/localtime` links to `/usr/share/zoneinfo/UTC`
  (or `../usr/share/zoneinfo/UTC`); `/etc/timezone` contains `UTC`;
  `timedatectl show -p Timezone --value` prints `UTC`. The zone name is
  exactly `UTC`: the fresh image's `Etc/UTC` is the same zone under another
  name and does not satisfy v2.
- **Packages**: `unzip`, `zip`, `acl` still installed. **`iotop` removed**:
  uninstalled, not merely left out of the config (any dpkg status but
  `installed`; `apt-get remove` and `purge` both qualify, and since `iotop`
  has no conffiles both leave it unknown to dpkg). **`fail2ban` added**:
  installed, its service `fail2ban` enabled and active, and the server
  answers `fail2ban-client ping`. fail2ban keeps the package's default
  configuration (which enables the `sshd` jail).
- **`/etc/motd`**: the role is `api`; the other lines are unchanged:

  ```
  Welcome to <hostname>.
  Role: api
  This host is managed by configuration management. Local changes will be overwritten.
  ```

- **journald drop-in**: `50-bench.conf` contains

  ```
  [Journal]
  SystemMaxUse=500M
  ```

  and `systemd-journald` was restarted after it was written (its
  `ActiveEnterTimestamp` is later than the file's new modification time).

Nothing else changes; the directory `/etc/systemd/journald.conf.d` stays.

## Drift

Made by `drift.sh` on a host in the v1 state:

- `timedatectl set-timezone America/New_York`. On Ubuntu 24.04 this changes
  only `/etc/localtime` (now linking to `America/New_York`); `/etc/timezone`
  still says `Europe/Berlin`.
- `/etc/motd` overwritten with the single line `Hand-edited message of the day`.

Applying v1 again must restore the v1 state: the timezone `Europe/Berlin`
(link and `/etc/timezone`) and the templated `/etc/motd`. The drop-in is not
touched by the drift, so applying v1 again need not restart journald.

## Notes

- **Restart semantics.** verify.sh compares journald's `ActiveEnterTimestamp`
  (microseconds) with the drop-in's mtime, so a restart before the write, a
  missing restart, or rewriting the unchanged file (a new mtime) without a
  restart all fail. Restarting on every run passes verify but shows up as a
  change in the no-op apply, which the benchmark measures.
- **Validation.** journald drop-ins have no validator (journald ignores
  unknown keys), so nothing is validated before writing.
- **Timezone.** Changing the timezone restarts nothing: restarting cron,
  rsyslog or other services afterwards is out of scope. The hardware clock
  mode (`LocalRTC=no`) and NTP stay as they are.
- **Hostname.** Benchmark hostnames contain no dots, so the short hostname,
  the node name and the FQDN the host reports are the same; any of the
  tool's hostname facts renders the same text.
- **Packages.** The prepared host's package lists are fresh; refreshing them
  is not required. Package upgrades, which recommended packages or
  dependencies come along, and autoremoving what `iotop` pulled in are out
  of scope.
- **fail2ban.** The Ubuntu package enables and starts its service on install;
  the config should still declare the service enabled and running, as a
  practitioner would, so that a stopped fail2ban is started again. Jail
  configuration is out of scope. Every tool connects with a key, so the
  default `sshd` jail never bans the controller.
- **Out of scope**: the dynamic MOTD (`/etc/update-motd.d`, pam_motd
  settings), journald settings other than `SystemMaxUse`, and journald's
  actual disk usage.
