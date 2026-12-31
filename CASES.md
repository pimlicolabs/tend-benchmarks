# Cases

Thirteen cases run on a single Ubuntu server and two run on a fleet of
three. All except `fleet` include a config edit after the drift repair.

- **Additions and updates** include `baseline`, `nginx-site`,
  `docker-compose`, `postgres`, `git-deploy`, `swap-sysctl` and `line-edits`.
- **Edits with removal** include `users-ssh`, `firewall`, `binary-service`,
  `cron-logrotate`, `many-files`, `app-instances` and `fleet-roles`.
  These carry the `removal` tag in `case.json`.

`spec.md` in each case directory is the precise, tool-agnostic definition and
`verify.sh` checks it. The briefs below are where the specs started.

| id | what it covers |
|---|---|
| `baseline` | timezone, packages, a templated file using host facts, a service restarted when its drop-in changes |
| `users-ssh` | groups, users, authorized keys, sudoers (validated), sshd hardening drop-in (validated, reload on change) |
| `nginx-site` | package, templated vhost, enable by symlink, remove the default site, static content, validate and reload |
| `firewall` | ufw default policies and rules, enabled, without locking out ssh |
| `docker-compose` | a third-party apt repository and signing key, Docker Engine, a group membership, a compose app kept running |
| `postgres` | a database server, roles and databases with a secret password, a conf.d drop-in (restart) and pg_hba (reload) |
| `binary-service` | release tarball with checksum, extract, system user, systemd unit, restart on upgrade |
| `cron-logrotate` | a script, scheduled jobs, logrotate policy, a log directory with ownership |
| `git-deploy` | an app from a git repository, a build step and a service restarted when the code changes |
| `swap-sysctl` | a swap file (fstab), kernel parameters live and persisted, limits |
| `line-edits` | edit lines and blocks in files the distribution owns (/etc/hosts, /etc/environment, /etc/login.defs) |
| `many-files` | 100 files from one template: per-resource overhead and removal of what left the config |
| `app-instances` | one service defined once and run as several instances: a module, role or function used per instance, one edit that reaches all, removal of a whole instance |
| `fleet` | `users-ssh` v1 on 3 hosts at once |
| `fleet-roles` | 3 hosts from a JSON list, a role each: accounts, motd and `/etc/hosts` everywhere, nginx on web hosts, Redis on the db host with a group value; a host leaves a role |

## Briefs

### baseline
- v1: timezone `Europe/Berlin`; packages `unzip`, `zip`, `iotop`, `acl` installed
  (none preinstalled on the image); `/etc/motd` from a template that includes
  the host's own hostname (a fact) and the role `web`; journald drop-in
  `/etc/systemd/journald.conf.d/50-bench.conf` with `SystemMaxUse=200M`,
  and `systemd-journald` restarted when the drop-in changes.
- v2 keeps the original packages and adds a running `fail2ban` service.
  The timezone becomes `Etc/UTC`, the journal limit becomes 500M and
  the role becomes `api`.
- drift: timezone set to `America/New_York` by hand; `/etc/motd` overwritten.

### users-ssh
- v1: group `admins`; users `alice` and `bob` (bash, home `/home/<name>`,
  members of `admins`), each with one authorized key (keys in the case
  directory); `/etc/sudoers.d/admins`: `%admins ALL=(ALL) NOPASSWD:ALL`, mode
  0440, validated with visudo before it is written; sshd drop-in
  `/etc/ssh/sshd_config.d/10-hardening.conf`: `PasswordAuthentication no`,
  `PermitRootLogin prohibit-password`, `X11Forwarding no`, `MaxAuthTries 3`,
  validated with `sshd -t`, ssh reloaded when it changes.
- v2: `bob` removed (account gone); `carol` added (in `admins`, with a key);
  `alice` gets a second key; `MaxAuthTries 5`.
- drift: a line appended to the sshd drop-in; alice's `authorized_keys` deleted.
- The `bench` user must keep working throughout.

### nginx-site
- v1: nginx installed, enabled, running; `/etc/nginx/sites-available/bench`
  from a template (`server_name bench.example.com`, `listen 80`, root
  `/var/www/bench`, gzip on); enabled by a symlink in `sites-enabled`; the
  `default` site disabled; `/var/www/bench/index.html` says `Hello from bench v1`;
  config validated (`nginx -t`) and nginx reloaded when it changes.
- v2: `listen 8080`, `server_name app.example.com`; index says
  `Hello from bench v2`. Keep `robots.txt` and add `/var/www/bench/health` with `ok`.
- drift: the `sites-enabled` symlink deleted and nginx stopped.

### firewall
- v1: ufw installed and enabled; default deny incoming, allow outgoing;
  allow `22/tcp`, `80/tcp`, `443/tcp`.
- v2: the `80/tcp` rule removed; `8443/tcp` allowed from `10.0.0.0/8` only.
- drift: the `443/tcp` rule deleted by hand.
- ssh must never be blocked, at any point.

### docker-compose
- v1: Docker Engine from Docker's apt repository (key in `/etc/apt/keyrings`),
  packages `docker-ce`, `docker-ce-cli`, `containerd.io`,
  `docker-compose-plugin`; docker enabled and running; user `deploy` exists
  and is in the `docker` group; compose project `/opt/whoami/compose.yaml`
  running `traefik/whoami` at a pinned tag on host port 8080, kept running
  (and back after a reboot).
- v2: a newer pinned tag and host port 8081. Keep the earlier image for rollback.
- drift: the project's container stopped (`docker compose down`).

### postgres
- v1: PostgreSQL 16 (Ubuntu's); role `app` (LOGIN, password from
  `BENCH_DB_PASSWORD`, never shown in tool output); database `appdb` owned
  by `app`; `/etc/postgresql/16/main/conf.d/90-bench.conf` with
  `listen_addresses = '*'` and `max_connections = 50` (restart on change);
  pg_hba line `host appdb app 10.0.0.0/8 scram-sha-256` (reload on change).
- v2 adds database `analytics` owned by `app` and raises `max_connections`
  to 80. Keep the existing pg_hba rule and login.
- drift: `90-bench.conf` edited by hand and postgres stopped.

### binary-service
- v1: Prometheus `node_exporter` from the GitHub release tarball of a pinned
  version, checksum verified; binary at `/usr/local/bin/node_exporter` (0755);
  system user `node_exporter` (no login shell); systemd unit running it with
  `--web.listen-address=:9100 --collector.systemd`, enabled and running.
- v2: a newer pinned version (service restarted onto it); listen `:9200`;
  `--collector.systemd` dropped.
- drift: the service stopped and the binary's mode changed to 0700.

### cron-logrotate
- v1: `/usr/local/bin/backup-etc` (0755) that tars `/etc` into
  `/var/backups/etc-<date>.tar.gz` and keeps the newest 7; run daily at 02:30
  as root; a second job `cleanup-tmp` hourly as root; `/var/log/bench-app`
  owned `www-data:adm` 0750; `/etc/logrotate.d/bench-app` for
  `/var/log/bench-app/*.log`: daily, rotate 14, compress, missingok,
  notifempty, `create 0640 www-data adm`.
- v2: backup at 03:15; `cleanup-tmp` removed; rotate 30.
- drift: the backup job deleted by hand.
- A job may live in root's crontab or in `/etc/cron.d`; verify accepts both.

### git-deploy
- v1: system user `app`; `https://github.com/octocat/Spoon-Knife` cloned to
  `/srv/app` (owned by `app`), tracking branch `main`; a build step that runs
  whenever the checked-out commit changes and writes the commit id to
  `/srv/app/REVISION`; systemd service `spoon` serving `/srv/app` on port
  8000 (`python3 -m http.server`) as `app`, restarted when the code changes.
- v2: deploy a specific older commit (a pinned SHA) instead of the branch;
  port 8001.
- drift: the service stopped and `REVISION` deleted.

### swap-sysctl
- v1: 1 GiB swap file `/swapfile` (0600, active, in `/etc/fstab`);
  `/etc/sysctl.d/90-bench.conf` with `vm.swappiness = 10`,
  `net.core.somaxconn = 8192`, `fs.file-max = 200000`, applied live;
  `/etc/security/limits.d/90-bench.conf` with nofile 65535 for all users.
- v2 sets `vm.swappiness = 20`, `net.core.somaxconn = 16384` and nofile
  131072. Keep `fs.file-max = 200000` on disk and in the running kernel.
- Drift resets live swappiness to 60 and turns off swap.

### line-edits
- v1: in `/etc/hosts`, entries `10.0.0.10 db.internal` and `10.0.0.11
  cache.internal`, the rest of the file untouched; in `/etc/environment`,
  `APP_ENV=production` with the existing `PATH` line kept; in
  `/etc/login.defs`, `UMASK 027` replacing the distribution's `UMASK 022`.
- v2 moves `db.internal` to `10.0.0.20`, keeps `cache.internal` and sets
  `APP_ENV=staging`.
- Drift changes `db.internal` and resets the umask to 022.

### many-files
- v1: directory `/etc/bench/sites`; 100 files `site-001.conf` …
  `site-100.conf` from one template, each with its own name and port
  (9000 + n).
- v2: the template changes (all 100 files change); sites 081–100 removed.
- drift: 5 files deleted and 5 edited by hand.

### app-instances
- An instance `<name>` with a port and a message is: a system user
  `svc-<name>` (no login shell); `/srv/<name>` owned by it, with an
  `index.html` that holds the message; `/etc/instances/<name>.env` with
  `PORT=<port>`; a systemd unit `instance-<name>.service` running
  `python3 -m http.server` on that port in that directory as that user, enabled
  and running, restarted when its unit or env file changes. It is defined once,
  with the tool's own unit of reuse (a tend module, an Ansible role or included
  task file, a pyinfra function), and used once per instance.
- v1: `alpha` on 8081, `beta` on 8082, `gamma` on 8083.
- v2: `beta` removed whole (service, unit, user, files); `delta` added on 8084;
  `gamma` moves to 8093 with a new message; the unit gains `Restart=always`,
  one edit that must reach every instance.
- drift: `alpha`'s service stopped; `gamma`'s `index.html` overwritten.

### fleet
- `users-ssh` v1 on 3 fresh hosts at once (cold apply, then a no-op apply).
  Uses `users-ssh`'s implementations and `verify.sh`; no files of its own
  besides `case.json`.

### fleet-roles
- Three hosts, which the harness lists in `hosts.json` (name, address, role)
  as Terraform would; each implementation reads the file in its tool's own
  way. Every step is one command of the tool for all three.
- v1: `web-1` and `web-2` are web hosts, `db-1` the db host. Every host:
  group `ops`, user `deploy` in it with one authorized key,
  `/etc/sudoers.d/ops` (validated), `/etc/motd` from a template with the
  host's name and role, and a line in `/etc/hosts` for every host of the
  fleet. Web hosts: nginx with `/etc/nginx/conf.d/fleet.conf` (port 8080,
  validated, reload on change) and a page that names the host and the db
  host's address. The db host: `redis-server` with a templated `redis.conf`,
  bound to localhost and the host's own address, `maxmemory 64mb` from a
  value of the db group, restarted when the file changes.
- v2: `web-2` gets the role `spare` (nginx, the site and the page are
  removed there); a second user `carol` on every host; `maxmemory 128mb`.
- drift: on `web-1` the page overwritten and nginx stopped; on `db-1`
  `deploy`'s `authorized_keys` deleted.
- All the steps of a single-host scenario; `verify.sh` runs on every host.
