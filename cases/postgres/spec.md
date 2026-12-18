# postgres

## Summary

Ubuntu's PostgreSQL 16 with an application role whose password is a secret
taken from the environment, a database owned by that role, a `conf.d`
drop-in whose settings need a restart, and a client-authentication rule in
`pg_hba.conf` that needs only a reload. v2 adds a second database, raises
`max_connections` and moves the authentication rule to another network,
removing the old rule.

## v1

1. **Package** `postgresql`, Ubuntu 24.04's metapackage, installed from the
   Ubuntu archive (it pulls in `postgresql-16`, at the time of writing
   `16.16-0ubuntu0.24.04.1` from `noble-updates`). No other repository
   (no apt.postgresql.org). Installing it creates and starts the cluster
   `16/main`: port 5432, configuration in `/etc/postgresql/16/main`, data in
   `/var/lib/postgresql/16/main`. Use that cluster; do not create, drop or
   re-initialise any cluster.

2. **Service**: the distribution's unit `postgresql` enabled and active, and
   the cluster's unit `postgresql@16-main` active (the cluster is online).
   Manage the server through the `postgresql` unit: restarting or reloading
   it restarts or reloads the cluster, and starting it starts the cluster.

3. **Drop-in** `/etc/postgresql/16/main/conf.d/90-bench.conf`: a regular
   file, owner `postgres`, group `postgres`, mode `0644`, with exactly this
   content (two lines, each ending with a newline, nothing else):

   ```
   listen_addresses = '*'
   max_connections = 50
   ```

   The value of `max_connections` may come from a template variable; it
   renders as shown. Near its end the distribution's `postgresql.conf` has
   `include_dir = 'conf.d'`, so these settings override its own
   `max_connections = 100` and its default `listen_addresses` (localhost).
   Do not edit `postgresql.conf`.

   **Restart on change.** Both settings take effect only when the server
   starts, so whenever this file is created or its content changes, the
   server is restarted (`systemctl restart postgresql`); a reload is not
   enough. Afterwards the running server reports `max_connections` = `50`
   and `listen_addresses` = `*`, and listens on `0.0.0.0:5432` and
   `[::]:5432`.

4. **Role `app`**: can log in (`LOGIN`), and is not `SUPERUSER`,
   `CREATEDB`, `CREATEROLE`, `REPLICATION` or `BYPASSRLS`. Its password is
   the value of the environment variable `BENCH_DB_PASSWORD` on the machine
   that runs the tool (the harness sets `bench-Secret-1` when it is not
   set). The server stores it as a SCRAM-SHA-256 verifier (PostgreSQL 16's
   default `password_encryption`): send the password itself, or a
   SCRAM-SHA-256 verifier, never an MD5 hash. The password must never
   appear in the tool's output: not in an apply, a dry run or a diff.

5. **Database `appdb`**, owner `app`, created with the cluster's defaults
   (template `template1`, encoding `UTF8`, locale `C.UTF-8` on this image):
   do not set a template, encoding, locale, tablespace or connection limit.

6. **Client authentication**: `/etc/postgresql/16/main/pg_hba.conf` (it
   stays owner `postgres`, group `postgres`, mode `0640`) gets the rule

   ```
   host appdb app 10.0.0.0/8 scram-sha-256
   ```

   after the distribution's rules, which stay as they are. The file then
   holds exactly eight rules, the distribution's seven:

   ```
   local   all             postgres                                peer
   local   all             all                                     peer
   host    all             all             127.0.0.1/32            scram-sha-256
   host    all             all             ::1/128                 scram-sha-256
   local   replication     all                                     peer
   host    replication     all             127.0.0.1/32            scram-sha-256
   host    replication     all             ::1/128                 scram-sha-256
   ```

   and the new one. No two of these rules can match the same connection,
   so their order does not matter: appending the line, or a tool that
   rewrites or re-sorts the file (Ansible's `postgresql_pg_hba`), or one
   that manages the whole file with these eight rules are all accepted.
   Comments, blank lines and the whitespace between fields are free, and
   the network may be written `10.0.0.0/8` or `10.0.0.0 255.0.0.0`.

   **Reload on change.** Whenever the file changes, the server is reloaded
   (`systemctl reload postgresql`, or `SELECT pg_reload_conf()`); a
   `pg_hba.conf` change needs no restart. Afterwards the running server has
   loaded the file (its configuration load time is later than the file's
   modification time), and PostgreSQL reports no error in it.

**Observable result**: `app` logs in with the password over TCP to
`127.0.0.1` (the distribution's rule) and, through the new rule, to
`appdb` at the host's own `10.x` address (every droplet has two: the
anchor address on `eth0` and the VPC address on `eth1`).

## v2

Applied to a host in the v1 state. Changes:

1. **Database `analytics`**, owner `app`, created with the cluster's
   defaults like `appdb`.
2. The drop-in `90-bench.conf` says `max_connections = 80`; its content is
   now exactly:

   ```
   listen_addresses = '*'
   max_connections = 80
   ```

   and the server is restarted for it: the running server reports
   `max_connections` = `80`.
3. **Removed:** the rule `host appdb app 10.0.0.0/8 scram-sha-256`: its
   line is deleted from `pg_hba.conf` (`verify.sh` reads the rules
   PostgreSQL parses, so it cannot tell a deleted line from a commented-out
   one, but deleting is what is meant). It is replaced by

   ```
   host appdb app 192.168.0.0/16 scram-sha-256
   ```

   so the file again holds exactly eight rules: the distribution's seven
   and this one. The server has loaded the new file: `app` can no longer
   reach `appdb` from the host's `10.x` address (`no pg_hba.conf entry`).

Unchanged from v1: the package, the service, the role `app`, its attributes
and password, the database `appdb` and its owner, `listen_addresses`, and
the owners and modes of both files.

## Drift

`drift.sh`, on a host in the v1 state:

1. edits `90-bench.conf` by hand: `max_connections = 200`, and a line
   `work_mem = '64MB'` appended;
2. stops the server: `systemctl stop postgresql`, which stops the cluster
   `postgresql@16-main` too (`drift.sh` waits until it is down).

Applying v1 again must restore the drop-in's exact content and leave the
server running on it: `postgresql` and `postgresql@16-main` active, and the
running server reporting `max_connections` = `50` (the file changed, so the
restart rule applies; starting the stopped server with the restored file
satisfies it).

## Notes

- **The secret.** Implementations read `BENCH_DB_PASSWORD` from the
  environment of the tool's process; it is never written into the
  implementation's files. `verify.sh` and `reference.sh` run on the target
  through `sudo`, which does not pass the variable on, so they use the value
  the harness sets, `bench-Secret-1`. Whether the value appears in a tool's
  output can be checked by searching the logs that `./bench scenario
  --logdir` writes. Where else a tool leaves it on the target (its state
  files, the process list while it runs) is out of scope, but worth
  recording as a gap.
- **Setting the password on every run** is allowed. Telling whether the
  stored verifier already matches takes recomputing it from its salt
  (Ansible's `postgresql_user` does) or a login attempt; a tool that does
  neither sets the password each time, and if it then reports a change on
  every run, its no-op apply is not idempotent. That is recorded as it is,
  not worked around.
- **Restart versus reload** is what the case measures: `listen_addresses`
  and `max_connections` are server-start settings; `pg_hba.conf` is re-read
  on reload. `verify.sh` checks that the server started after the drop-in
  last changed, that it runs with the drop-in's values, and that it loaded
  `pg_hba.conf` after that file last changed (modification times against
  `pg_postmaster_start_time()` and `pg_conf_load_time()`), so a file whose
  content is already right must not be rewritten. In v1 and v2 both files
  change in the same run and the restart covers both; reloading as well is
  harmless.
- **No validation step is required** before writing either file: their
  content is fixed by this spec, and PostgreSQL has no checker for a single
  drop-in or `pg_hba.conf` that a tool could run before writing.
  `verify.sh` checks that PostgreSQL reports no error in its configuration
  files (`pg_file_settings`) or in `pg_hba.conf` (`pg_hba_file_rules`).
- **Client libraries.** A tool may install what it needs to talk to
  PostgreSQL on the target (Ansible's `community.postgresql` modules need
  `python3-psycopg2`); `verify.sh` ignores extra packages.
- **`INHERIT`** is not checked: `app` is a member of no role, PostgreSQL
  defaults to `INHERIT` and pyinfra's `postgres.role` to `NOINHERIT`.
- **Out of scope:** TLS (the distribution's snakeoil certificate stays as
  it is), the firewall (`listen_addresses = '*'` exposes port 5432 on the
  public address, where every client is rejected by `pg_hba.conf`),
  privileges and objects inside the databases, other roles, backups,
  tuning beyond the two settings, and removing PostgreSQL. Nothing is
  dropped in v2: `appdb` stays.
- An install takes about 25 seconds on an `s-1vcpu-2gb` droplet.
