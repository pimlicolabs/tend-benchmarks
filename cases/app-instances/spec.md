# app-instances

## Summary

One small web service, run several times on one host. An instance has a name,
a port and a message, and is always the same set of things: a system user, a
directory with one page, an environment file, and a systemd unit that serves
the directory on the port as that user. The config defines an instance once
and uses the definition once per instance. v2 removes one instance whole, adds
one, moves one to another port with a new message, and adds one line to the
unit: a single edit of the shared definition that must reach every instance.

| instance | v1 port | v1 message | v2 port | v2 message |
|---|---|---|---|---|
| `alpha` | `8081` | `Welcome to alpha` | `8081` | `Welcome to alpha` |
| `beta` | `8082` | `Beta is for testing` | removed | removed |
| `gamma` | `8083` | `Gamma, first edition` | `8093` | `Gamma, second edition` |
| `delta` | not there | not there | `8084` | `Delta has just opened` |

Everything below runs as root on the target. File contents are given byte for
byte: LF line endings and a final newline.

## v1

The three instances `alpha`, `beta` and `gamma`, with the values above.

### Shared directory

- `/etc/instances`: directory, `root:root`, `0755`. It holds the env files of
  all instances and belongs to none of them: it is declared once, outside the
  definition of an instance.
- `/srv` stays as the image has it: `root:root`, `0755`, and empty but for the
  instances' directories.

### An instance `<name>`

`<port>` and `<message>` are the instance's values.

**User**

- Group `svc-<name>`: a system group (GID below 1000).
- User `svc-<name>`: a system account (UID below 1000), primary group
  `svc-<name>`, no supplementary groups, home `/nonexistent`, shell
  `/usr/sbin/nologin`, no password (locked: `passwd -S svc-<name>` reports
  `L`). The home directory is only the passwd field: `/nonexistent` is not
  created and must not exist.

**Page**

- `/srv/<name>`: directory, `svc-<name>:svc-<name>`, `0755`.
- `/srv/<name>/index.html`: regular file, `svc-<name>:svc-<name>`, `0644`,
  content exactly `<message>` and a newline. For `alpha`:

  ```text
  Welcome to alpha
  ```

- `/srv/<name>` holds nothing else (no backups, temporary or hidden files).

**Env file**

- `/etc/instances/<name>.env`: regular file, `root:root`, `0644`, content
  exactly `PORT=<port>` and a newline. For `alpha`:

  ```text
  PORT=8081
  ```

**Unit**

- `/etc/systemd/system/instance-<name>.service`: regular file, `root:root`,
  `0644`, content exactly:

  ```ini
  [Unit]
  Description=Instance <name>
  After=network.target

  [Service]
  Type=exec
  User=svc-<name>
  Group=svc-<name>
  EnvironmentFile=/etc/instances/<name>.env
  ExecStart=/usr/bin/python3 -m http.server $PORT --directory /srv/<name>

  [Install]
  WantedBy=multi-user.target
  ```

  `<name>` stands for the instance's name, in five places. `$PORT` is literal:
  systemd puts the value from the env file there when it starts the service.
  The port itself is not in the unit.
- There are no drop-ins for the unit: neither
  `instance-<name>.service.d/` nor `instance-.service.d/`, which systemd would
  apply to every instance.

**Service**

- `instance-<name>.service` is enabled (started at boot) and running, and
  systemd has loaded the current unit file (`daemon-reload` after it changes,
  so `NeedDaemonReload=no`).
- Its main process runs as `svc-<name>:svc-<name>`, with exactly the command
  line `/usr/bin/python3 -m http.server <port> --directory /srv/<name>` and
  with `PORT=<port>` in its environment.
- It listens on TCP `0.0.0.0:<port>` (`http.server`'s default bind address on
  this image; IPv4 only).
- `GET http://127.0.0.1:<port>/` answers 200 with exactly the bytes of
  `index.html`: the message and a newline.

### Exactly these instances

There is no other instance and no part of one:

- `/srv` holds exactly `alpha`, `beta` and `gamma`;
- `/etc/instances` holds exactly `alpha.env`, `beta.env` and `gamma.env`;
- the entries named `instance-*` under `/etc/systemd/system` are exactly the
  three unit files and their three links in `multi-user.target.wants`, and
  these are the only `instance-*` units systemd has loaded;
- the users and the groups whose name starts with `svc-` are exactly
  `svc-alpha`, `svc-beta` and `svc-gamma`.

### Restart on change

- `http.server` has no reload: an instance's service is **restarted** when an
  apply changed its unit file or its env file, after both are in place and, if
  the unit file changed, after `systemctl daemon-reload`. The restart may come
  right after the instance's files or at the end of the apply. A service that
  is not running is started.
- Only that instance is restarted: a new port for one instance leaves the
  others running.
- A change of `index.html` alone restarts nothing: `http.server` reads the
  page from disk for every request.
- An apply that has nothing to change writes nothing and restarts nothing.
- verify sees a restart as: the service entered the active state no earlier
  than the last write of its unit file and the last write of its env file, its
  process has the env file's port on its command line and in its environment,
  and the restart policy systemd has loaded is the unit's (`no`, systemd's
  default, in v1). Implementations must not set file mtimes themselves.

### Defined once, used once per instance

This is what the case is about. verify cannot see it; it is judged by reading.

- The implementation has **one definition** of an instance, in the tool's own
  unit of reuse: a tend module, an Ansible role or included task file, a
  pyinfra function. It is kept in the implementation's directory, with the unit
  template it needs.
- The definition takes three values, the name, the port and the message, and
  holds everything under "An instance `<name>`": user, page, env file, unit
  and service. None of that is written a second time elsewhere. The message is
  a value of its own: it is not made from the name.
- The config **uses the definition once per instance**, as separate uses or as
  one use over a list or map of instances, whichever a practitioner of the
  tool would write.
- The unit is one template. systemd's own way to share a unit, a template unit
  `instance-@.service`, is not used: the case compares the tools' means of
  reuse, not systemd's.

## v2

v1's config, edited as follows and applied to a host in the v1 state.
Everything not listed stays as in v1. The instances are now `alpha`, `gamma`
and `delta`.

1. **The unit gains one line, for every instance.** `Restart=always`, right
   after `ExecStart`. The `[Service]` section becomes:

   ```ini
   [Service]
   Type=exec
   User=svc-<name>
   Group=svc-<name>
   EnvironmentFile=/etc/instances/<name>.env
   ExecStart=/usr/bin/python3 -m http.server $PORT --directory /srv/<name>
   Restart=always
   ```

   and the unit is otherwise unchanged. It is one edit, in the one definition.
   It reaches `alpha`, whose own values do not change, as well as `gamma` and
   `delta`: all three unit files hold the line, systemd has loaded it
   (`systemctl show -p Restart` prints `always` for each), and `alpha` and
   `gamma` are restarted after the write.
2. **`gamma` moves.** Port `8093`, message `Gamma, second edition`: its env
   file is `PORT=8093`, its page is the new message, and after one restart
   (which covers this and the new line) it answers on `0.0.0.0:8093`.
3. **`delta` is added**: an instance like the others, port `8084`, message
   `Delta has just opened`.
4. **`beta` is removed, whole.** Gone means:
   - its service is stopped: no process serves `/srv/beta`, and nothing
     listens on port 8082;
   - `/etc/systemd/system/instance-beta.service` and its link
     `multi-user.target.wants/instance-beta.service` are deleted (not masked),
     and systemd no longer knows the unit
     (`systemctl show -p LoadState instance-beta.service` prints `not-found`,
     and the unit is inactive, not failed);
   - the user and the group `svc-beta` are deleted: no entry in passwd, shadow,
     group or gshadow;
   - `/etc/instances/beta.env` is deleted;
   - `/srv/beta` is deleted with everything in it.

   `/etc/instances` stays.

Nothing listens on `gamma`'s old port 8083. "Exactly these instances" holds as
in v1, for `alpha`, `delta` and `gamma`: `/srv`, `/etc/instances`, the
`instance-*` units and the `svc-*` accounts have nothing else.

## Drift

After v1 is applied:

```sh
systemctl stop instance-alpha.service
echo 'edited by hand' >/srv/gamma/index.html
```

Applying v1 again starts `alpha`'s service, which is still enabled, and writes
`gamma`'s page, whose owner and mode have not changed. `gamma` needs no
restart, and `beta` is not touched.

## Notes

- **Order.** Within an instance: the group and user, then the directory and
  the page, the env file and the unit, then the service. For a removal the
  other way round: the service is stopped before its user is deleted, since
  `userdel` refuses a user that still runs a process. The order among
  instances does not matter: no port or path passes from one to another.
- **What v2 needs to remove `beta`** comes with v2's edit, as in every case. v1
  holds nothing that only a later removal would use, such as a `state` value
  that is always `present`; in v2 it may go into the shared definition or
  beside it. Applying v2 a second time changes nothing.
- **`$PORT`, not `${PORT}`.** Both mean the same to systemd here. `$PORT`
  needs no escaping in any of the tools' template languages.
- **Values are plain.** No message holds a character that YAML, HCL, Python or
  a shell would treat specially inside quotes. The names, ports and messages
  may be written in any form the tool likes, as long as the bytes on the host
  are these.
- **python3** (3.12, `/usr/bin/python3`) is part of the image and needs no
  management; declaring the package is allowed, not required. Nothing is
  downloaded or installed: the apply times are the tools' own.
- **No validation step** applies: the unit's content is fixed by this spec, and
  `Type=exec` makes `systemctl start` and `restart` fail when the command
  cannot be executed.
- **Not observable afterwards**, and so judged by reading: that the instance is
  defined once; that only the changed instances are restarted, and none for a
  new page; that one restart covers both of `gamma`'s changes.
- **Out of scope:** UID and GID numbers (`delta` may get the one `beta` had);
  the GECOS field; a reverse proxy, TLS and the firewall; hardening of the
  unit; instances on several hosts (the fleet cases); the journal, which keeps
  `beta`'s old log lines.
- verify does not check how the state was produced. It reads the services from
  systemd and `/proc`, the sockets from `ss`, and the pages with `curl` on the
  target (all preinstalled on Ubuntu 24.04).
