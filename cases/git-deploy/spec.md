# git-deploy

## Summary

Deploy an app straight from its git repository: a system user `app`, the
public repository `octocat/Spoon-Knife` cloned into `/srv/app` and owned by
`app`, following the branch `main`; a build step that runs as `app` whenever
the checked-out commit changes and records the commit in `/srv/app/REVISION`;
and a systemd service `spoon` that serves `/srv/app` with
`python3 -m http.server` as `app`, restarted after every build and every
change to its unit. v2 pins an older commit instead of following the branch,
which removes two files from the working tree, and moves the service to port
8001.

| value | v1 | v2 |
|---|---|---|
| repository | `https://github.com/octocat/Spoon-Knife` | same |
| revision | branch `main`, followed | commit `a30c19e3f13765a3b48829788bc1cb8b4e95cee4` |
| port | `8000` | `8001` |

The branch `main` of Spoon-Knife has three commits and has not moved since
2014; its newest commit is `d0dd1f61b33d64e29d8bc1372a94ef6a2fee76a9`
("Pointing to the guide for forking"). v2's commit is the first one, "Created
index page for future collaborative edits":

| commit | tracked files |
|---|---|
| `d0dd1f61b33d64e29d8bc1372a94ef6a2fee76a9` (tip of `main`) | `README.md`, `index.html`, `styles.css` |
| `a30c19e3f13765a3b48829788bc1cb8b4e95cee4` | `index.html` |

`index.html` is the same file in both (SHA-256
`2b3919976ed3c3d176da250161d0d1c71052d518c4e56d63bcc57343e0e754e9`).

Every file this spec gives in full is a regular file with LF line endings and
a final newline; the code blocks give contents byte for byte.

## v1

### Package

- Package `git` from Ubuntu's archive, any version: installed. The image
  ships it (2.43); the config declares it anyway, since the deploy depends on
  it.
- `python3` (3.12, `/usr/bin/python3`) is part of the image and needs no
  management; declaring it is allowed, not required.

### User

- Group `app`: a system group (GID below 1000).
- User `app`: a system account (UID below 1000), primary group `app`, no
  supplementary groups, home `/srv/app`, shell `/usr/sbin/nologin`, no
  password (locked: `passwd -S app` reports `L`).
- The home is the app's directory, and the user is created without creating
  it (no `useradd --create-home`): skeleton files such as `.bashrc`,
  `.profile` or `.bash_logout` in `/srv/app` would make it non-empty, so the
  clone would fail, and would be served. See "Checkout" for what `/srv/app`
  may contain.

### App directory

- `/srv/app`: a directory, `app:app`, mode `0755`, created before the clone
  (`app` cannot create entries in `/srv`). `git clone` into an existing empty
  directory is allowed.
- `/srv` stays as the image has it: `root:root`, `0755`.

### Checkout

- `/srv/app` is a non-bare working tree whose repository is the directory
  `/srv/app/.git` (no bare repository, no `--separate-git-dir`).
- It has exactly one remote, `origin`, whose URL is exactly
  `https://github.com/octocat/Spoon-Knife` (no `.git` suffix, no
  credentials).
- **Following `main`.** `HEAD` is the local branch `main`
  (`git symbolic-ref HEAD` prints `refs/heads/main`), whose upstream is
  `origin/main` (`branch.main.remote = origin`,
  `branch.main.merge = refs/heads/main`, as `git clone --branch main` sets
  up). `HEAD` and `origin/main` are both at the newest commit of the remote's
  `main`, as `git ls-remote https://github.com/octocat/Spoon-Knife
  refs/heads/main` reports it (`d0dd1f6…` today). The config names the branch,
  never a commit. Every apply fetches from `origin` and moves the checkout to
  the branch's newest commit (there are no local commits to keep); an apply
  that finds it there changes nothing.
- A full or a shallow clone: either is allowed. (A shallow clone has to fetch
  the older commit in v2.)
- **The working tree** holds exactly the files of the checked-out commit,
  unmodified, plus `REVISION`: `git status --porcelain --untracked-files=all
  --ignored` prints exactly one line, `?? REVISION`. No tracked file is
  modified or missing, and nothing else is untracked or ignored (no skeleton
  files, no tool's temporary files, no `.gitconfig`).
- **Ownership.** `/srv/app` and everything under it, the working tree and
  `.git` alike, recursively, is owned by `app:app`. Modes inside are what git
  creates under umask 022 and are not checked, except `REVISION`'s.
- **No `safe.directory` exception.** There is no `safe.directory` entry in the system config (`/etc/gitconfig`) or in root's
  or `app`'s global config. Root's git refuses to work in a repository owned
  by another user ("detected dubious ownership"): run git on `/srv/app` as
  `app`, or as root with a one-off `-c safe.directory=/srv/app` on the command
  line (which leaves nothing behind), as long as the ownership above holds at
  the end.

### Build

The build stands in for a real build step, such as `npm ci && npm run build`.
It is this shell command, run as `app` in `/srv/app`:

```sh
git rev-parse HEAD > REVISION
```

The same command with absolute paths (`git -C /srv/app rev-parse HEAD >
/srv/app/REVISION`) is the same build. It runs as a command: an
implementation does not write `REVISION` itself from a commit id it obtained
(no file, copy or template resource for `REVISION`).

- **Output** `/srv/app/REVISION`: a regular file, `app:app`, mode `0644` (what
  the shell redirection creates as `app` under umask 022), content the
  40-character id of the checked-out commit and a newline (41 bytes). At the
  tip of `main`:

  ```text
  d0dd1f61b33d64e29d8bc1372a94ef6a2fee76a9
  ```

- **When it runs.** After the checkout, whenever `REVISION` does not hold the
  checked-out commit: on the first deploy, after an apply moved the checkout
  to another commit, and when `REVISION` is missing (as after the drift, when
  the commit has not changed). An apply in which the commit did not change and
  `REVISION` is present does not run it. Both usual ways of writing this
  satisfy the spec: "the checkout changed in this apply, or `REVISION` does not
  exist" (a handler plus a `creates`-style guard), and "`REVISION` differs from
  `git rev-parse HEAD`" (a guard command).

### Unit

`/etc/systemd/system/spoon.service`: `root:root`, mode `0644`, exactly:

```ini
[Unit]
Description=Spoon-Knife static site
After=network.target

[Service]
Type=exec
User=app
Group=app
ExecStart=/usr/bin/python3 -m http.server 8000 --directory /srv/app
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
```

The port is the one configured value in it. Written from a template, the
`ExecStart` line is `/usr/bin/python3 -m http.server `, the port as a bare
integer, then ` --directory /srv/app`. A template is optional; only the
rendered bytes are checked. There are no drop-ins for the unit (no
`/etc/systemd/system/spoon.service.d/`).

### Service

- `spoon.service` is enabled (started at boot) and running, and systemd has
  loaded the current unit file (`daemon-reload` after it changes, so
  `NeedDaemonReload=no`).
- Its main process runs as `app:app` with exactly the command line
  `/usr/bin/python3 -m http.server 8000 --directory /srv/app`.
- It listens on TCP `0.0.0.0:8000` (`http.server`'s default bind address on
  this image; IPv4 only).
- `GET http://127.0.0.1:8000/` answers 200 with exactly the bytes of
  `/srv/app/index.html`; `GET /REVISION` answers 200 with exactly the content
  of `REVISION`; `GET /styles.css` answers 200 with exactly the bytes of
  `/srv/app/styles.css`.

### Restart on change

- `http.server` has no reload: the service is **restarted** when the build
  ran or the unit file changed in that apply, after both the build and the
  unit are in place and, if the unit changed, after `systemctl daemon-reload`.
  One restart covers both. A service that is not running is started (after
  the build). An apply that neither builds nor changes the unit does not
  restart the service.
- verify sees this as: the service entered the active state no earlier than
  the last write of the unit file and the last write of `REVISION`.
  Implementations must not set file mtimes themselves.

## v2

v1's config, edited as follows. Everything not listed stays as in v1 (package,
user, directory, remote, ownership, the build command, the rest of the unit,
enabled and running).

- **Revision**: the commit `a30c19e3f13765a3b48829788bc1cb8b4e95cee4`, pinned
  by its full id in the config, instead of the branch. `HEAD` is detached at
  that commit (`git symbolic-ref -q HEAD` fails; it is what `git checkout
  <commit>` leaves). The local branch `main` and `origin/main` may stay; they
  are not checked. A pinned commit is not moved by later applies, whatever the
  branch does.
- The working tree is exactly that commit's files, `index.html`, plus
  `REVISION` (`git status --porcelain --untracked-files=all --ignored` prints
  exactly `?? REVISION`), all owned by `app:app`.
- The build runs again (the commit changed): `REVISION` is

  ```text
  a30c19e3f13765a3b48829788bc1cb8b4e95cee4
  ```

- **Port** `8001`: the `ExecStart` line is exactly

  ```ini
  ExecStart=/usr/bin/python3 -m http.server 8001 --directory /srv/app
  ```

  and the unit is otherwise unchanged.
- The service is restarted onto it after the build and after `daemon-reload`:
  its command line is `/usr/bin/python3 -m http.server 8001 --directory
  /srv/app`, it listens on `0.0.0.0:8001`, `GET http://127.0.0.1:8001/REVISION`
  returns the pinned commit and a newline, and it entered the active state no
  earlier than the last write of the unit and of `REVISION`.

Removals, all checked:

- `HEAD` no longer follows `main`: it is detached.
- `/srv/app/README.md` and `/srv/app/styles.css`, which v1's commit has and
  v2's does not, are gone (the checkout removes them);
  `GET http://127.0.0.1:8001/styles.css` and `/README.md` answer 404.
- Nothing listens on port 8000.

## Drift

After v1 is applied:

```sh
systemctl stop spoon
rm /srv/app/REVISION
```

Applying v1 again runs the build (the commit is unchanged, but `REVISION` is
missing) and then starts the service; it is still enabled.

## Notes

- **Semantics that matter.** The checkout belongs to `app`; the build runs as
  `app`, after the checkout, only when `REVISION` is out of date; the service
  is restarted, not reloaded, after a build or a unit change, and only then,
  with `daemon-reload` before it when the unit changed; v1 follows the branch
  on every apply, v2 stays on its pinned commit.
- **Order.** User and group, then `/srv/app`, then the checkout, the build,
  the unit, and the service.
- **A failed build.** If the build fails after an apply moved the checkout,
  the next apply finds the commit unchanged and `REVISION` present but stale.
  The "checkout changed or `REVISION` missing" guard would not rebuild then;
  comparing `REVISION` with `HEAD` would. The scenario does not test this, and
  both guards are allowed.
- **No validation step** applies: the unit's content is fixed by this spec,
  and `Type=exec` makes `systemctl start` and `restart` fail when the command
  cannot be executed.
- **Network.** The apply clones and fetches from GitHub over HTTPS (no
  credentials). verify asks GitHub too: it compares `HEAD` with
  `git ls-remote` for `main`, so v1 stays correct if the branch ever moves.
- **The app user's home** is `/srv/app`, so tools that switch to `app` with
  `sudo -H` (Ansible's `become_user`, pyinfra's `_sudo_user`) or run commands
  in the user's home (tend's `exec`) start there. Anything they leave in it
  shows up as an untracked file.
- **Out of scope:** private repositories, deploy keys and ssh `known_hosts`;
  submodules and Git LFS; release directories switched by a symlink
  (Capistrano style), rollbacks and keeping old releases; a reverse proxy,
  TLS and the firewall; that `http.server` also serves `.git` (harmless for
  this public demo repository; a real deploy serves a build output); other
  branches; uninstalling.
- verify does not check how the state was produced. It runs git as root with
  `-c safe.directory=/srv/app` and `--no-optional-locks`, so it writes
  nothing, reads the service from systemd and `/proc`, the sockets from `ss`,
  and the responses with `curl` on the target.
- One small clone (16 objects) and no package to install: a first apply takes
  seconds on an `s-1vcpu-2gb` droplet.
