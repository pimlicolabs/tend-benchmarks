# swap-sysctl

## Summary

Kernel and resource tuning done on almost every new server: a swap file that
is active now and comes back at boot, kernel parameters (sysctl) that are set
in the running kernel and persisted in a `sysctl.d` file, and a per-process
open-files limit for every login, root included. v2 retunes two parameters,
drops the third from the config, and raises the limit. The drift changes
live state only (a parameter set by hand, the swap turned off), which no
config file on disk shows.

Everything below runs as root on the target. "root:root 0644" means owner
root, group root, mode 0644. The two config files are checked by what they
set, the way their readers parse them, not byte for byte: each section shows
the content as a template would write it (every line ending in `\n`) and
lists the equivalent forms that are accepted.

| value | v1 | v2 |
|---|---|---|
| `/swapfile` | 1 GiB, active, in `/etc/fstab` | unchanged |
| `vm.swappiness` | `10` | `20` |
| `net.core.somaxconn` | `8192` | `16384` |
| `fs.file-max` | `200000` | removed from the config |
| `nofile` (soft and hard, `*` and `root`) | `65535` | `131072` |

The fresh image has no swap, `vm.swappiness = 60`, `net.core.somaxconn =
4096` (the kernel default since Linux 5.4), `fs.file-max =
9223372036854775807` (raised to the maximum by systemd at boot), an empty
`/etc/security/limits.d` and a `limits.conf` with only comments. No file read
at boot sets any of the three parameters.

## v1

### Swap file `/swapfile`

- A regular file (not a symlink), root:root 0600, exactly 1 GiB:
  1073741824 bytes, fully allocated (no holes: `swapon` refuses a sparse
  file). Creating it with `fallocate -l 1G /swapfile` or with
  `dd if=/dev/zero of=/swapfile bs=1M count=1024` gives the same end state;
  either is fine.
- Formatted as swap with `mkswap` (signature `SWAPSPACE2`; the label and UUID
  are not pinned). The mode is 0600 before `mkswap` and `swapon` run.
- Active: `/proc/swaps` lists `/swapfile` with type `file` and size `1048572`
  (KiB: 1 GiB less the 4 KiB header page), and it is the only active swap.
  The priority is the kernel's default (no `pri=` option); it is not checked.
- Persisted in `/etc/fstab`: exactly one entry whose first field is
  `/swapfile`, with exactly these six fields:

  ```
  /swapfile none swap sw 0 0
  ```

  Fields may be separated by any run of spaces or tabs (`ansible.posix.mount`
  writes single spaces, the image's own lines use tabs). Every other line of
  `/etc/fstab` is left as it is; `verify.sh` checks that the root
  filesystem's entry is still there.
- Created once. An existing `/swapfile` of the right size with a swap
  signature is never recreated or reformatted (running `mkswap` on an active
  swap file would destroy what is swapped out); a run that finds it inactive
  only runs `swapon /swapfile`.

### Kernel parameters: `/etc/sysctl.d/90-bench.conf`

A regular file, root:root 0644, that sets exactly these three parameters,
each exactly once, and nothing else. As a template or a static file would
write it:

```
vm.swappiness = 10
net.core.somaxconn = 8192
fs.file-max = 200000
```

Equivalent forms are accepted, since `sysctl.d(5)` reads them the same:
`key=value` without blanks around `=` (what `ansible.posix.sysctl` writes),
any order of the three lines, and comment lines (starting with `#` or `;`)
and blank lines anywhere. Keys are written with dots, as above, and without
the `-` prefix. Not accepted: a key set twice (even to the same value), a
key not in the table, or a stale value next to the new one.

- **Applied live.** After every apply, the running kernel has these values:
  `sysctl -n vm.swappiness` prints `10`, `sysctl -n net.core.somaxconn`
  prints `8192`, `sysctl -n fs.file-max` prints `200000`. This holds whether
  or not the file changed in that run: a live value changed by hand while
  the file stayed the same (the drift) is set back. Loading the file
  (`sysctl -p /etc/sysctl.d/90-bench.conf`, `sysctl --system`, or restarting
  `systemd-sysctl.service`) or setting each parameter (`sysctl -w`) are all
  fine.
- **Persisted.** These three parameters are set in no other file read at
  boot: not in `/etc/sysctl.conf` (which Ubuntu reads through
  `/etc/sysctl.d/99-sysctl.conf`, a symlink to it, and which would win over
  `90-bench.conf`), and not in any other `*.conf` file of `/etc/sysctl.d`,
  `/run/sysctl.d`, `/usr/local/lib/sysctl.d` or `/usr/lib/sysctl.d`. So the
  value each one gets at boot is the one in `90-bench.conf`. No other
  sysctl file is written.

### Open-files limit: `/etc/security/limits.d/90-bench.conf`

A regular file, root:root 0644, with exactly these four entries and nothing
else. As a template or a static file would write it:

```
* soft nofile 65535
* hard nofile 65535
root soft nofile 65535
root hard nofile 65535
```

- Equivalent forms accepted: fields separated by any run of spaces or tabs
  (`community.general.pam_limits` writes tabs), any order of the four lines,
  comments (pam_limits ignores everything from `#` to the end of a line, so
  whole comment lines and trailing comments) and blank lines. Not accepted:
  the `-` type in place of the `soft` and `hard` pair, a duplicated entry, or
  any other entry.
- Why `root`: in `limits.conf(5)` the wildcard `*` does not apply to root, so
  "every user" needs the explicit `root` lines.
- Effect: a new session of any user that goes through `pam_limits` (sshd,
  sudo, su and runuser all do on Ubuntu) gets a soft and a hard `nofile`
  limit of 65535: `runuser -u root -- sh -c 'ulimit -Sn; ulimit -Hn'` prints
  `65535` twice, and so does the same for the user `nobody`.
- Nothing is applied to running processes, nothing is restarted, and there
  is no reboot: sessions that are already open (including the tool's own)
  keep their limits.

## v2

The v1 config edited. Applied to a host in the v1 state, it must leave:

1. **`vm.swappiness = 20`**, in the file and live.
2. **`net.core.somaxconn = 16384`**, in the file and live.
3. **`fs.file-max` removed**: the line is gone from
   `/etc/sysctl.d/90-bench.conf`, and no file read at boot sets it. The file
   sets exactly the two remaining parameters, each once:

   ```
   vm.swappiness = 20
   net.core.somaxconn = 16384
   ```

   (the same equivalent forms as in v1 are accepted). The live value of
   `fs.file-max` is not checked: see Notes.
4. **`nofile` 131072**: `/etc/security/limits.d/90-bench.conf` has exactly
   these four entries (the same equivalent forms as in v1), and a new
   session of root and of `nobody` gets soft and hard 131072:

   ```
   * soft nofile 131072
   * hard nofile 131072
   root soft nofile 131072
   root hard nofile 131072
   ```

Unchanged: `/swapfile` (still active, same size, not recreated), its
`/etc/fstab` entry, and the modes and owners of both files.

## Drift

Made by `drift.sh` on a host in the v1 state, both on live state only:

1. `sysctl -w vm.swappiness=60`: the running kernel's value goes back to the
   image default; `/etc/sysctl.d/90-bench.conf` is not touched.
2. `swapoff /swapfile`: the swap is turned off; `/swapfile` and its
   `/etc/fstab` entry are not touched.

Applying v1 again must restore `vm.swappiness` to `10` in the running kernel
and make `/swapfile` active again, without recreating or reformatting it.
Neither file changed, so seeing this drift needs a tool that compares the
live state, not only the files.

## Notes

- **No reboot.** Persistence is checked from the files (`/etc/fstab`, the
  `sysctl.d` files), not by rebooting the target.
- **Removing a parameter does not reset it.** Deleting `fs.file-max` from
  `90-bench.conf` changes what the host gets at boot (systemd's maximum
  again), but neither `sysctl -p`, `sysctl --system` nor a tool's sysctl
  module puts a running kernel's value back. The live value is therefore
  not checked in v2: leaving `200000` until the next boot (what a
  practitioner gets with every tool's usual building block) and writing
  the default back are both accepted.
- **Validation.** sysctl has no dry run that would check a file without
  applying it, and `limits.conf` has no validator; the values are fixed by
  this spec, so nothing is validated before writing.
- **Restart and reload.** No service is restarted or reloaded for the limits
  (pam_limits reads its files at each session start) or for swap. For sysctl,
  only the live values matter (see "Applied live"); restarting
  `systemd-sysctl.service` is one accepted way to load them, not a
  requirement. A no-op apply should change nothing; re-applying values that
  are already live shows up as a change, which the benchmark measures.
- **Not observable afterwards.** `verify.sh` cannot see whether `/swapfile`
  was recreated or reformatted on a later run; that is judged by reading
  each implementation, whose swap steps must be guarded (create only when
  the file is missing, `swapon` only when it is not active).
- **Order.** None of the three parts depends on another.
- **Preinstalled, not managed:** `procps` (`sysctl`), `util-linux` (`mkswap`,
  `swapon`, `fallocate`), `pam_limits`, the directories `/etc/sysctl.d` and
  `/etc/security/limits.d`.
- **Out of scope:** resizing or moving the swap file; swap priority, zswap
  and zram; `systemd`'s `DefaultLimitNOFILE` and services' `LimitNOFILE=`
  (`limits.d` does not apply to systemd services); `fs.nr_open`; every
  parameter not in the table; the image's own `sysctl.d` files (left as they
  are).
