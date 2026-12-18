# binary-service

## Summary

Install software that has no apt package the way it is usually done: download
the release tarball of a pinned version, verify it against a pinned SHA-256,
install the binary from it, and run it as a dedicated system user under a
systemd unit. The software is Prometheus `node_exporter` (amd64). v2 upgrades
to a newer pinned version, which must restart the service onto the new binary,
moves the listener to another port, drops a collector flag and removes the old
version's download.

| value | v1 | v2 |
|---|---|---|
| version | `1.12.1` | `1.13.1` |
| tarball SHA-256 | `b51d8a76aa2a9156a55d501aca6276fae09e262259a5e4e831d2c2222f084e63` | `5c00c5234f1ee45900b25539a5a0ab82146a098c15c16a4ec3bc855b597a6477` |
| binary SHA-256 (checked by verify only) | `1108f7453ecfe4a72f131c73b69537c171840ad4f1713a2402328ad56cf12e09` | `5c7887543589ddea913d4fe0b29a2e32ca644646d9b0dcaf91e3d6cc767440e1` |
| listen address | `:9100` | `:9200` |
| extra collectors | `systemd` | none |

The tarball checksums are the `linux-amd64` lines of each release's
`sha256sums.txt`. The tarball URL is
`https://github.com/prometheus/node_exporter/releases/download/v<version>/node_exporter-<version>.linux-amd64.tar.gz`.

## v1

### System user

- Group `node_exporter`: a system group (GID below 1000).
- User `node_exporter`: a system account (UID below 1000), primary group
  `node_exporter`, no supplementary groups, home `/nonexistent`, shell
  `/usr/sbin/nologin`, no password (locked: `passwd -S node_exporter` reports
  `L`). The home directory is only the passwd field: `/nonexistent` is not
  created and must not exist.

### Download

- Directory `/opt/node_exporter`, `root:root`, `0755`.
- `/opt/node_exporter/node_exporter-1.12.1.linux-amd64.tar.gz`, `root:root`,
  `0644`, downloaded from
  `https://github.com/prometheus/node_exporter/releases/download/v1.12.1/node_exporter-1.12.1.linux-amd64.tar.gz`.
- The download is verified against the SHA-256 above before anything uses it,
  and a mismatch fails the apply without touching the installed binary. The
  checksum is a literal in the configuration, next to the version; it is not
  fetched from `sha256sums.txt` at apply time.
- The tarball stays on disk: it is what tells each tool, on the next run, that
  this version is already downloaded.

### Binary

- `/usr/local/bin/node_exporter`: a regular file (not a symlink), `root:root`,
  `0755`, whose content is the member `node_exporter-1.12.1.linux-amd64/node_exporter`
  of that tarball. The archive's members belong to UID/GID 1001 and root's tar
  keeps that by default, so the ownership has to be set.
- Two ways of extracting are allowed, and they are the only two allowed states
  of `/opt/node_exporter`:
  - extract only the binary: `/opt/node_exporter` holds the tarball alone;
  - extract the whole archive into `/opt/node_exporter` and install the binary
    from there: `/opt/node_exporter` holds the tarball and the directory
    `node_exporter-1.12.1.linux-amd64/` (with `node_exporter`, `LICENSE`,
    `NOTICE`; its ownership and modes are not checked).
- Nothing from the archive is left anywhere else: no `node_exporter*` entry in
  `/tmp` or `/var/tmp`, and nothing in `/usr/local/bin` but the binary (no
  `LICENSE`, `NOTICE` or `node_exporter-*`).

### Unit

`/etc/systemd/system/node_exporter.service`, `root:root`, `0644`, exactly this
content (ending with a single newline):

```ini
[Unit]
Description=Prometheus Node Exporter
Documentation=https://github.com/prometheus/node_exporter
Wants=network-online.target
After=network-online.target

[Service]
Type=exec
User=node_exporter
Group=node_exporter
ExecStart=/usr/local/bin/node_exporter --web.listen-address=:9100 --collector.systemd
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
```

The `ExecStart` line is where configured values land. Written as a template, it
is the binary path, then `--web.listen-address=` followed by the listen address,
then one `--collector.<name>` per extra collector, in order, separated by single
spaces, with no trailing space. With `:9100` and `[systemd]` it renders as above.
There are no drop-ins for the unit (no `/etc/systemd/system/node_exporter.service.d/`).

### Service

- `node_exporter.service` is enabled (started at boot) and running, and systemd
  has loaded the current unit file (`daemon-reload` after it changes, so
  `NeedDaemonReload=no`).
- Its process runs as `node_exporter:node_exporter`, with exactly the command
  line `/usr/local/bin/node_exporter --web.listen-address=:9100 --collector.systemd`,
  and executes the current `/usr/local/bin/node_exporter` (the same inode, not a
  replaced or deleted copy).
- It listens on TCP port 9100 on all addresses (`ss` shows `*:9100`).
- `GET http://127.0.0.1:9100/metrics` answers 200, with a
  `node_exporter_build_info{...}` series whose label is `version="1.12.1"` and
  the line `node_scrape_collector_success{collector="systemd"} 1`.

### Restart on change

- When an apply changes the binary or the unit file, the service is restarted
  (node_exporter has no reload), after both are in place and, if the unit file
  changed, after `daemon-reload`. verify sees this as: the process executes the
  current binary's inode, its command line matches the unit, and the service
  entered the active state no earlier than the unit file's last write.
- An apply that has nothing to change downloads nothing, writes nothing and does
  not restart the service.

## v2

Everything not listed here stays as in v1 (user, group, directory, paths,
modes, owners, the rest of the unit).

- Version `1.13.1`: `/opt/node_exporter/node_exporter-1.13.1.linux-amd64.tar.gz`
  (`root:root`, `0644`) from
  `https://github.com/prometheus/node_exporter/releases/download/v1.13.1/node_exporter-1.13.1.linux-amd64.tar.gz`,
  verified against `5c00c5234f1ee45900b25539a5a0ab82146a098c15c16a4ec3bc855b597a6477`.
  `/usr/local/bin/node_exporter` (`root:root`, `0755`) is its
  `node_exporter-1.13.1.linux-amd64/node_exporter` member.
- Listen address `:9200`, and no extra collectors: the `ExecStart` line is
  exactly

  ```ini
  ExecStart=/usr/local/bin/node_exporter --web.listen-address=:9200
  ```

  and the unit file is otherwise unchanged.
- The service is restarted onto the new binary and unit: the process's command
  line is `/usr/local/bin/node_exporter --web.listen-address=:9200`, it executes
  the 1.13.1 binary, it listens on `*:9200`, and
  `GET http://127.0.0.1:9200/metrics` reports `version="1.13.1"`.

Removals:

- `/opt/node_exporter/node_exporter-1.12.1.linux-amd64.tar.gz` is deleted, and
  so is `/opt/node_exporter/node_exporter-1.12.1.linux-amd64/` if v1 extracted
  it. `/opt/node_exporter` holds the 1.13.1 tarball, plus
  `node_exporter-1.13.1.linux-amd64/` if this implementation extracts the whole
  archive, and nothing else.
- `--collector.systemd` is gone from the unit and the command line, and the
  metrics have no `collector="systemd"` series.
- Nothing listens on port 9100.

## Drift

After v1 is applied:

```sh
systemctl stop node_exporter
chmod 0700 /usr/local/bin/node_exporter
```

Applying v1 again restores mode `0755` and then starts the service. The order
matters: the `node_exporter` user cannot execute a `0700` root-owned binary, so
until the mode is fixed the start fails (`status=203/EXEC`), and with
`Type=exec` `systemctl start` reports that failure.

## Notes

- Semantics that matter: the checksum is checked before the tarball is used;
  the binary is owned by root, not by the archive's UID 1001; the service is
  restarted, not reloaded, when the binary or the unit changes, and only then;
  the unit is reloaded into systemd before that restart; v2 removes the old
  version's files.
- `Type=exec` rather than `simple`: `systemctl start` then waits until the
  binary has been executed and fails when it cannot be, so a tool that starts
  the service too early sees an error instead of a unit stuck in
  `auto-restart`.
- A running executable cannot be overwritten in place (`Text file busy`):
  install the new binary as a new file renamed over the old one, which is what
  every tool's copy does, or stop the service first.
- The binary checksums are not a configuration input: they let verify recognise
  the right binary. Implementations verify the tarball.
- Templates are optional. An implementation may write the unit from a template
  fed with the listen address and collectors, or as a literal; only the
  rendered bytes are checked.
- Out of scope: socket activation, TLS and basic auth (`--web.config.file`),
  the textfile collector, a firewall, other architectures (the targets are
  x86_64), GPG signatures (node_exporter publishes none) and uninstalling.
- verify does not check how the state was produced. It reads the service's
  state from systemd and `/proc`, the listening sockets from `ss`, and the
  metrics with `curl` on the target (both preinstalled on Ubuntu 24.04).
