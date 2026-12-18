# cron-logrotate

## Summary

A maintenance script, two scheduled jobs that run as root, and a log
directory with a logrotate policy. v2 moves the backup job to another time,
removes the cleanup job and keeps more rotated logs.

## v1

1. **Script** `/usr/local/bin/backup-etc`: a regular file, owner `root`,
   group `root`, mode `0755`, content byte for byte the case input
   `cases/cron-logrotate/files/backup-etc` (implementations copy that file
   into their own directory):

   ```bash
   #!/bin/bash
   # Archive /etc into /var/backups/etc-<YYYY-MM-DD>.tar.gz and keep the newest 7.
   set -euo pipefail

   umask 077
   tar -czf "/var/backups/etc-$(date +%F).tar.gz" -C / etc
   printf '%s\n' /var/backups/etc-*.tar.gz | head -n -7 | xargs -r rm -f --
   ```

2. **Job `backup-etc`**: runs the command `/usr/local/bin/backup-etc` as
   root, daily at 02:30 host time: schedule `30 2 * * *`.

3. **Job `cleanup-tmp`**: runs the command
   `find /tmp -xdev -type f -mtime +7 -delete` as root, hourly at minute 0:
   schedule `0 * * * *` (`@hourly` is the same schedule and is accepted).

   **Where a job lives.** Each job is one entry in exactly one of:

   - root's crontab (the one `crontab -u root` installs and lists), as the
     line `<schedule> <command>`, for example
     `30 2 * * * /usr/local/bin/backup-etc`;
   - a file in `/etc/cron.d`, as the line `<schedule> root <command>`, for
     example `30 2 * * * root /usr/local/bin/backup-etc`. The file must be
     one cron reads: a regular file whose name has only letters, digits,
     `_` and `-` (no dot), owner `root`, group `root`, mode `0644`, ending
     with a newline.

   The two jobs may live in different places, and in `/etc/cron.d` they may
   share a file or have one each. Comment lines (a tool's marker such as
   `#Ansible: backup-etc` or `# pyinfra-name=backup-etc`) and blank lines
   are allowed; fields may be separated by any run of blanks. No job may be
   duplicated anywhere: exactly one entry runs each command. `/etc/crontab`,
   `/etc/cron.daily/`, `/etc/cron.hourly/` and systemd timers are not
   accepted locations.

4. **Log directory** `/var/log/bench-app`: owner `www-data`, group `adm`,
   mode `0750`.

5. **Logrotate policy** `/etc/logrotate.d/bench-app`: a regular file, owner
   `root`, group `root`, mode `0644`, with exactly this content (4-space
   indent, a newline at the end, nothing else):

   ```
   /var/log/bench-app/*.log {
       daily
       rotate 14
       compress
       missingok
       notifempty
       create 0640 www-data adm
   }
   ```

   The rotate count may come from a template variable; it renders as shown.
   logrotate must accept the file (`logrotate -d` reports no error).

## v2

Applied to a host in the v1 state. Changes:

1. `backup-etc` runs daily at 03:15: schedule `15 3 * * *`, so the line is
   `15 3 * * * /usr/local/bin/backup-etc` in root's crontab or
   `15 3 * * * root /usr/local/bin/backup-etc` in `/etc/cron.d`. The 02:30
   entry is gone: there is still exactly one entry for `backup-etc`.
2. **Removed:** the `cleanup-tmp` job. No entry in root's crontab or in
   `/etc/cron.d` runs it. If it had a file of its own in `/etc/cron.d`,
   that file is deleted: no file in `/etc/cron.d` may be left holding no
   job.
3. The logrotate policy keeps 30 rotations: the line `    rotate 14`
   becomes `    rotate 30`; the rest of the file is unchanged.

Unchanged from v1: the script, its owner and mode; the log directory.

## Drift

`drift.sh` deletes the `backup-etc` job by hand, wherever it lives: the
job's line and the comment lines directly above it (its marker, if any) are
removed from root's crontab (through `crontab`) or from the `/etc/cron.d`
file that holds it, and a `/etc/cron.d` file left with no job is deleted.
`cleanup-tmp` is left as it is.

Applying v1 again must bring the job back, exactly once, at `30 2 * * *`,
with `cleanup-tmp` still present exactly once.

## Notes

- **No restart or reload.** cron picks up changes by itself: root's crontab
  is installed through `crontab` (or a tool's crontab module, which uses it),
  never by writing `/var/spool/cron/crontabs/root` directly, and cron
  re-reads `/etc/cron.d` when its files change. logrotate has no daemon; it
  reads its policies each time `logrotate.timer` runs it. Implementations
  must not restart cron.
- **No validation step is required** before writing the policy or a cron
  file: their content is fixed by this spec.
- **Preinstalled, not managed:** the `cron` and `logrotate` packages (cron
  enabled and running), the user `www-data`, the group `adm`, and
  `/var/backups` (root:root 0755) all come with the Ubuntu 24.04 image.
  Implementations do not install or configure them; `verify.sh` checks that
  cron is enabled and running only as a precondition.
- **Out of scope:** running the jobs (`verify.sh` neither runs the script nor
  waits for a schedule; the script is checked byte for byte), `MAILTO` and
  other environment lines in cron files, log files inside
  `/var/log/bench-app`, and the timezone (the host stays on UTC). Leftover
  comment lines in root's crontab are not checked.
- The directory is `0750` and its group `adm` has no write access, so
  logrotate needs no `su` directive to rotate in it.
