# line-edits

## Summary

Editing files the distribution owns instead of taking them over: a marked
block of host entries added to `/etc/hosts`, a variable added to
`/etc/environment` next to its `PATH` line, and the `UMASK` line of
`/etc/login.defs` changed in place. The config states only its own lines;
the rest of each file stays byte for byte as the image has it. v2 moves one
host entry to a new address, removes the other, and changes the variable's
value.

Everything below runs as root on the target. "root:root 0644" means owner
root, group root, mode 0644. File contents are given exactly, between the
fences: every line ends with a newline (`\n`, no `\r`), including the last,
blank lines shown are part of the content, and there are no trailing spaces.
`<hostname>` stands for the host's own hostname, what `uname -n` prints (on
the dev droplet `spec-line-edits`: `tb-dev-spec-line-edits`).

All three files exist on the fresh image, and each stays a regular file
(not a symlink), root:root 0644, throughout.

## v1

### `/etc/hosts`: a block of internal host entries

On the fresh image, cloud-init writes `/etc/hosts` at first boot from its
template `/etc/cloud/templates/hosts.debian.tmpl` (DigitalOcean's vendor data
sets `manage_etc_hosts: true`). It is these 15 lines, the last one empty:

```
# Your system has configured 'manage_etc_hosts' as True.
# As a result, if you wish for changes to this file to persist
# then you will need to either
# a.) make changes to the master file in /etc/cloud/templates/hosts.debian.tmpl
# b.) change or remove the value of 'manage_etc_hosts' in
#     /etc/cloud/cloud.cfg or cloud-config from user-data
#
127.0.1.1 <hostname> <hostname>
127.0.0.1 localhost

# The following lines are desirable for IPv6 capable hosts
::1 localhost ip6-localhost ip6-loopback
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters

```

After v1, the file is that content, unchanged, followed by this block of
four lines appended at the end (the original's empty last line now
separates the block from the rest):

```
# BEGIN internal hosts
10.0.0.10 db.internal
10.0.0.11 cache.internal
# END internal hosts
```

So the whole file, 19 lines, is:

```
# Your system has configured 'manage_etc_hosts' as True.
# As a result, if you wish for changes to this file to persist
# then you will need to either
# a.) make changes to the master file in /etc/cloud/templates/hosts.debian.tmpl
# b.) change or remove the value of 'manage_etc_hosts' in
#     /etc/cloud/cloud.cfg or cloud-config from user-data
#
127.0.1.1 <hostname> <hostname>
127.0.0.1 localhost

# The following lines are desirable for IPv6 capable hosts
::1 localhost ip6-localhost ip6-loopback
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters

# BEGIN internal hosts
10.0.0.10 db.internal
10.0.0.11 cache.internal
# END internal hosts
```

- The marker lines are exactly `# BEGIN internal hosts` and
  `# END internal hosts`. Between them, one entry per line: the address, one
  space, the name; no aliases, no other lines.
- The markers identify the block: when they are found, the lines between
  them are replaced in place; when they are not, the block is appended at
  the end of the file. Applying it again changes nothing.
- No blank line is added before or after the block.
- Result: `getent hosts db.internal` resolves to `10.0.0.10` and
  `getent hosts cache.internal` to `10.0.0.11` (`hosts: files dns` in
  `/etc/nsswitch.conf`; glibc reads `/etc/hosts` on every lookup).

### `/etc/environment`: `APP_ENV`

On the fresh image `/etc/environment` is one line, which the `libpam-modules`
package's postinst wrote:

```
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin"
```

After v1 it is exactly:

```
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin"
APP_ENV=production
```

- The line is `APP_ENV=production`: no quotes and no `export` (the file is
  read by `pam_env` as `KEY=VALUE` lines, not by a shell).
- A line that starts with `APP_ENV=` is the variable's line: when there is
  one, it is replaced in place; when there is none, the line is appended at
  the end. There is exactly one such line. The `PATH` line is kept as it is.
- Result: a new login session gets the variable from `pam_env`:
  `su -l root -c 'printenv APP_ENV'` prints `production`.

### `/etc/login.defs`: `UMASK 027`

`/etc/login.defs` is a conffile of the package `login`
(`1:4.13+dfsg1-4ubuntu3.2` on the image; dpkg records the md5 of the
package's file, `6577ffcffe56502b0e9a79ee8e5bb8c6`, and the fresh file
matches it). Its line 151 sets the default umask: `UMASK`, two tab
characters, `022`.

- After v1, that line, in place, is exactly `UMASK 027` (one space), and
  every other line of the file is unchanged: the file is the package's file
  with only line 151 different.
- A line that starts with `UMASK` followed by whitespace is the setting's
  line; the comments that mention `UMASK` (lines 131, 135, 137 and 142, and
  the `HOME_MODE` comment at line 155) are not, and stay as they are. There
  is exactly one setting line.
- Result: `pam_umask` (in `/etc/pam.d/common-session`) gives new login
  sessions this umask: `su -l root -c umask` prints `0027`.

### Edit, do not take over

The config owns only its block and its two lines. It must not carry a copy
of the rest of any of these files: a whole-file template or copy of
`/etc/hosts`, `/etc/environment` or `/etc/login.defs` reaches the same bytes
today but takes the file over, and would undo the distribution's own later
changes (a new `login.defs` from a package upgrade, a new hostname that
cloud-init writes into `/etc/hosts`).
This is judged by reading the implementation, as `verify.sh` cannot see it.
Where a tool has no building block for editing a line or a block in place,
its escape hatch is used, guarded so that it is idempotent, and the gap is
recorded.

## v2

The v1 config edited. Applied to a host in the v1 state, it must leave:

1. **The `/etc/hosts` block** replaced in place (still at the end of the
   file, same markers) by:

   ```
   # BEGIN internal hosts
   10.0.0.20 db.internal
   # END internal hosts
   ```

   - `db.internal` moved: `getent hosts db.internal` resolves to
     `10.0.0.20`, and no line of the file holds `10.0.0.10` any more.
   - **`cache.internal` removed**: no line of the file mentions
     `cache.internal`, and `getent hosts cache.internal` finds nothing (the
     lookup falls through to DNS, which has no such name).
   - The rest of the file is still the image's 15 lines, unchanged.

2. **`APP_ENV=staging`** replaces `APP_ENV=production` in place; the file is
   exactly:

   ```
   PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin"
   APP_ENV=staging
   ```

   No `APP_ENV=production` line remains, and `su -l root -c 'printenv
   APP_ENV'` prints `staging`.

3. **Unchanged**: `/etc/login.defs` (`UMASK 027` at line 151, the rest the
   package's file).

## Drift

Made by `drift.sh` on a host in the v1 state, with `sed -i` as a person
would (`sed -i` keeps the owner and the mode):

1. **The `db.internal` line edited by hand** inside the block:
   `10.0.0.10 db.internal` becomes `10.0.0.99 db.internal`. The markers and
   the `cache.internal` line are untouched.
2. **The distribution's `UMASK` line reinstated**: `UMASK 027` becomes
   `UMASK`, two tabs, `022` again, which makes `/etc/login.defs` the
   package's file byte for byte (what answering a dpkg conffile prompt with
   the package maintainer's version during an upgrade of `login` does).

Applying v1 again must restore the v1 state: `10.0.0.10 db.internal` in the
block and `UMASK 027`, each in place, with nothing else in either file
changed.

## Notes

- **Nothing to validate, nothing to restart.** None of the three files has
  a validator, and no service reads them: glibc reads `/etc/hosts` on every
  lookup (nscd is not installed), and `pam_env` and `pam_umask` read theirs
  at every login. Sessions and services already running keep their
  environment and umask; restarting anything is out of scope.
- **Positions.** `verify.sh` compares each whole file, so a block or line
  in another place than the spec says (a block inserted before
  `127.0.0.1 localhost`, a new `UMASK 027` line appended while the old line
  is commented out or deleted, `APP_ENV` before `PATH`) fails, and so does
  a duplicated line or block.
- **How `verify.sh` knows the original content.** `/etc/hosts`: it renders
  cloud-init's template with the host's name exactly as cloud-init did at
  first boot (byte-identical on the image; benchmark hostnames contain no
  dots, so the FQDN and the hostname in the `127.0.1.1` line are the same),
  and expects that followed by the block. `/etc/login.defs`: it puts the
  distribution's `UMASK` line back in place of `UMASK 027` and checks that
  the result has the md5 dpkg recorded for the conffile, read from dpkg at
  verify time (so an image with a newer `login` package works too).
  `/etc/environment`: the content above. A file replaced by a new inode
  (written to a temporary file and renamed) is fine, as long as it ends up
  a regular file, root:root 0644.
- **Markers.** `# BEGIN internal hosts` / `# END internal hosts` is what
  Ansible's `blockinfile` and pyinfra's `files.block` write with the marker
  `# {mark} internal hosts` and their default `BEGIN`/`END` marks.
- **Reboots.** On DigitalOcean cloud-init manages `/etc/hosts`
  (`manage_etc_hosts`), as the comment at its top says. This image's
  cloud-init writes the file from its template once per instance, so the block
  stays over a reboot. The case never reboots; editing the template or turning
  `manage_etc_hosts` off is out of scope.
- **umask of other users.** With `USERGROUPS_ENAB yes`, `pam_umask` copies
  the owner bits to the group bits for a user whose primary group is their
  own private group, so such users (like `bench`) get `0007` from
  `UMASK 027`. Only root's `0027` is checked.
- **Out of scope**: every other setting of `/etc/login.defs`
  (`HOME_MODE`, password aging, ...), `/etc/default/locale`, the umask of
  non-login shells and of systemd services, environment variables of
  systemd services (systemd does not read `/etc/environment`), IPv6
  entries, DNS records, and restoring the files' original content if the
  config is deleted.
