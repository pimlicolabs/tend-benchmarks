# fleet-roles

## Summary

A small fleet whose hosts another tool lists: three hosts, each with a name,
an address and a role, in a JSON file as Terraform would write it. Every host
gets the same accounts, a message of the day with its own name and role, and
the addresses of all hosts in `/etc/hosts`. The web hosts get nginx with a
page that names the db host. The db host gets Redis, bound to its own address
and with a memory limit that is a value of the db group. v2 takes one host
out of the web role (nginx and the site are removed there), adds a user on
every host and raises the memory limit.

Every step of the scenario is one command of the tool for all three hosts.
`verify.sh` then runs on each host.

Everything below is as root on the target. "root:root 0644" means owner
root, group root, mode 0644. The code blocks give file contents exactly:
every line ends with a newline, the last one too, and there are no trailing
spaces. `<name>`, `<address>` and `<role>` stand for the host's own entry in
`hosts.json`; `<db address>` is the address of the host whose role is `db`.

## The hosts

The harness writes `hosts.json` into the implementation's directory before
each command. It is a list, in this order:

```json
[
  {"name": "web-1", "address": "203.0.113.11", "role": "web"},
  {"name": "web-2", "address": "203.0.113.12", "role": "web"},
  {"name": "db-1", "address": "203.0.113.21", "role": "db"}
]
```

The addresses are those of the run's hosts: public IPv4 addresses, which the
tool connects to and which the host has on its own interface. For v2 the
file says `"role": "spare"` for `web-2`; nothing else in it changes.

| role | hosts in v1 | hosts in v2 | what a host of the role gets |
|---|---|---|---|
| `web` | `web-1`, `web-2` | `web-1` | nginx and the fleet site |
| `db` | `db-1` | `db-1` | Redis |
| `spare` | none | `web-2` | nothing of its own |

Rules for every implementation:

- Which hosts there are, and the name, address and role of each, comes
  from `hosts.json` alone. No implementation file names a host or holds an
  address: with other hosts in the file, the same config gives each of them
  what its role gets. What a role gets is in the config.
- The fleet has exactly one db host. An implementation finds it by its role.
- v1 knows the roles `web` and `db`. `spare` appears in v2.
- The four files that differ per host or per group (`/etc/motd`, the site's
  config, the page, `redis.conf`) are rendered from templates.
- The Redis memory limit is a value of the db group, kept where the tool
  keeps the values of a group, not written in the template.

## v1

### Every host

**Group `ops`**: a regular group, as `groupadd ops` makes it (GID ≥ 1000, the
number is not pinned). Its members are exactly `deploy`.

**User `deploy`**:

| what | state |
|---|---|
| account | a regular account: UID ≥ 1000 (not pinned) |
| primary group | a group named `deploy`, the user private group `useradd` creates |
| supplementary groups | exactly `ops` |
| shell | `/bin/bash` |
| home | `/home/deploy` in the passwd entry |
| password | none: the shadow field is `!` (any locked value that starts with `!` or `*` is the same) |
| `/home/deploy` | directory, `deploy:deploy`, mode `0750` |
| `/home/deploy/.ssh` | directory, `deploy:deploy`, mode `0700` |
| `/home/deploy/.ssh/authorized_keys` | regular file, `deploy:deploy`, mode `0600`, exactly the line of `files/deploy.pub` |

`files/deploy.pub` and `files/carol.pub` each hold one public key line that
ends in a newline (the private halves were thrown away):

| file | key |
|---|---|
| `deploy.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMsxtAoC4lmDrEihVi5VHbmnw4/DgidO41LX4Sqth9xP deploy@workstation` |
| `carol.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE9ZxiKDhJCUzV06uI4O7ate6kPKFgeWjbp+vLO0TvXZ carol@workstation` |

**`/etc/sudoers.d/ops`**: `root:root`, mode `0440`. The new content is
checked with `visudo -cf` before it replaces the file; content that fails is
never installed.

```
%ops ALL=(ALL) NOPASSWD:ALL
```

**`/etc/motd`**: `root:root`, mode `0644`, from a template. The fresh image
has no such file.

```
This is <name>, a <role> host of the bench fleet.
Changes made by hand will be overwritten.
```

**`/etc/hosts`**: every host of the fleet can be found by name on every
host, itself included. For each entry of `hosts.json`, `/etc/hosts` names
`<name>` on exactly one line, and that line starts with its `<address>`. How
the lines are written is free: one line per host or a marked block, anywhere
in the file. The rest of the file stays as the image has it (the `localhost`
lines, the `127.0.1.1` line with the droplet's hostname, the comments), and
the file stays `root:root 0644`. The entries are made from the list, one per
host, not written out by hand.

### Web hosts

- Package `nginx` from Ubuntu's archive, any version: installed.
- Service `nginx`: enabled and running.

`/etc/nginx/conf.d/fleet.conf`: `root:root`, mode `0644`, from a template
(4-space indentation):

```nginx
server {
    listen 8080;
    server_name <name>;
    root /var/www/fleet;
    index index.html;
}
```

`/var/www/fleet`: directory, `root:root`, mode `0755`.

`/var/www/fleet/index.html`: `root:root`, mode `0644`, from a template:

```html
<h1><name></h1>
<p>database: <db address>:6379</p>
```

When `fleet.conf` changes, the configuration is tested with `nginx -t` and
nginx is then reloaded, not restarted. A failed test fails the run and nginx
keeps what it had. (Validating the new file before it replaces the old one
does the same.) A change of the page reloads nothing. If nginx is not
running, it is started.

The package's own files stay as they are: `nginx.conf` (which includes
`conf.d/*.conf`), the default site on port 80, `/var/www/html`.

Observable: `nginx -t` passes, and `GET http://127.0.0.1:8080/` returns
exactly the page. The package starts nginx before the site's file is there,
so the page is served only after a reload.

### The db host

- Package `redis-server` from Ubuntu's archive, any version: installed.
- Service `redis-server`: enabled and running.

`/etc/redis/redis.conf`: owner `redis`, group `redis`, mode `0640` (as the
package has it), from a template. The whole file is these eight lines; the
package's own file, about 2 300 lines, is replaced:

```
bind 127.0.0.1 <address>
port 6379
protected-mode yes
pidfile /run/redis/redis-server.pid
logfile /var/log/redis/redis-server.log
dir /var/lib/redis
maxmemory 64mb
maxmemory-policy allkeys-lru
```

`64mb` is the db group's memory limit in v1.

When `redis.conf` changes, `redis-server` is restarted. A run that does not
change it does not restart it.

Observable: Redis answers `PING` on `127.0.0.1`; it listens on
`127.0.0.1:6379` and `<address>:6379` and on nothing else; the running
server reports `bind` as `127.0.0.1 <address>`, `maxmemory` as `67108864`
and `maxmemory-policy` as `allkeys-lru` (`redis-cli config get`), so it was
restarted after the file was written.

### What a host does not have

- A host that is not a web host: the package `nginx` is not installed, no
  nginx runs, nothing listens on port 8080, and neither
  `/etc/nginx/conf.d/fleet.conf` nor `/var/www/fleet` exists.
- A host that is not a db host: the package `redis-server` is not
  installed, and nothing listens on port 6379.
- No host has a user `carol`.

On a fresh host all of this is already so. It matters in v2.

## v2

v1's config, edited. The harness's `hosts.json` now gives `web-2` the role
`spare`. Everything not listed stays as in v1.

### `web-2` is no web host any more

What a web host gets is removed there: the package `nginx` (removed or
purged; `nginx-common` and other packages that came with it may stay), the
running nginx, the file `/etc/nginx/conf.d/fleet.conf` and the directory
`/var/www/fleet` with its page. Nothing listens on port 8080. It keeps what
every host has, and stays in every host's `/etc/hosts`. Its `/etc/motd` says
`spare`:

```
This is web-2, a spare host of the bench fleet.
Changes made by hand will be overwritten.
```

### A second user, `carol`, on every host

As `deploy` in every row of the table, with `carol` for `deploy` and the key
of `files/carol.pub`. The members of `ops` are then exactly `deploy` and
`carol`.

### The db group's memory limit is `128mb`

`redis.conf` has `maxmemory 128mb`, Redis is restarted, and the running
server reports `maxmemory` as `134217728`.

### `web-1`

It changes only by `carol`. Its nginx is neither reloaded nor restarted.

## Drift

On hosts in the v1 state. Nothing is done on `web-2`.

On `web-1`:

```sh
echo '<h1>down for maintenance</h1>' >/var/www/fleet/index.html
systemctl stop nginx
```

On `db-1`:

```sh
rm /home/deploy/.ssh/authorized_keys
```

Applying v1 again writes the page, starts nginx and writes the key file.

## Scripts

`verify.sh`, `drift.sh` and `reference.sh` run on one host and get the fleet
as arguments, since they cannot read `hosts.json` there:

```
verify.sh v1|v2 <name> <name>:<address>:<role>...
```

The first argument after the version is the host the script runs on. Then
comes every host of `hosts.json` for that version, in its order. The harness
runs `verify.sh` on every host, and `drift.sh` on the hosts that `case.json`
names under `drift`.

## Notes

- **Validation and reloads** cannot be seen in the end state, except that
  nginx serves the site and Redis runs with the file's values. They are
  checked by reading the implementations.
- **The address** in `hosts.json` is the one the host is reached at. A real
  fleet would list a private address beside it and bind Redis to that.
  `protected-mode yes` is Redis's default and stays: without a password,
  Redis serves only clients on the loopback address, so `verify.sh` talks to
  `127.0.0.1` and only looks at the socket on `<address>`.
- **`spare`** is a role like the others, with nothing of its own. A host
  without any role would need a rule in each tool for a missing value; a
  named role does not.
- **Removal.** `verify.sh` checks on every host that what belongs to another
  role is not there. An implementation needs to remove only what v2 takes
  away: nginx and the site on a host that was a web host.
- **Check mode on a fresh host.** `/etc/nginx/conf.d` and `/etc/redis`, and
  the user `redis`, exist only after the packages are installed.
- **Out of scope:** the hostname of the droplets (it stays as DigitalOcean
  set it), TLS, a firewall, a password for Redis, replication, the default
  nginx site, more than one db host, hosts that join or leave the fleet.
- One package install on each host: a first deploy takes about a minute on
  `s-1vcpu-2gb` droplets.
