# many-files

## Summary

One hundred small config files, `site-001.conf` … `site-100.conf` in
`/etc/bench/sites`, all rendered from one template, each with its own site
name and port. Nothing reads them: the case measures what each tool costs
per managed file (a first deploy of 100 files, a no-op run over 100 files,
finding 10 hand edits among them) and whether files that leave the config
are deleted. v2 changes the template, so every remaining file changes, and
drops sites 081–100, whose files must be deleted.

Everything below runs as root on the target. "root:root 0644" means owner
root, group root, mode 0644. File contents are given exactly, between the
fences: every line ends with a newline (`\n`, no `\r`), including the last,
and there are no blank lines or trailing spaces.

## v1

### Directories

- `/etc/bench`: directory, root:root 0755.
- `/etc/bench/sites`: directory, root:root 0755.

Neither exists on the fresh image.

### Sites

The sites are numbered `n` = 1 … 100. Site `n` has two values:

| value  | how it is formed                              | site 1     | site 7     | site 100   |
|--------|-----------------------------------------------|------------|------------|------------|
| `name` | `site-` and `n` as three digits, zero-padded  | `site-001` | `site-007` | `site-100` |
| `port` | 9000 + `n`, a plain decimal number            | `9001`     | `9007`     | `9100`     |

For each site, `/etc/bench/sites/<name>.conf` is a regular file (not a
symlink), root:root 0644, rendered from **one template** that lives in the
implementation (Jinja2 for Ansible and pyinfra, `templatefile` for tend).
The template takes the two variables `name` and `port`; the config computes
them for each site and renders the template once per site. Rendered content
of the template, with `<name>` and `<port>` standing for the site's values:

```
# Managed by configuration management. Local changes will be overwritten.
[site]
name = <name>
port = <port>
root = /srv/sites/<name>
```

For example `/etc/bench/sites/site-007.conf`:

```
# Managed by configuration management. Local changes will be overwritten.
[site]
name = site-007
port = 9007
root = /srv/sites/site-007
```

`/etc/bench/sites` holds exactly these 100 files and nothing else (no
backups, temporary files or hidden entries).

## v2

The v1 config edited in two ways. Applied to a host in the v1 state, it
must leave:

1. **The template changed.** The `port = <port>` line becomes
   `listen = 127.0.0.1:<port>`, and a line `access_log = /var/log/sites/<name>.log`
   is added at the end. The variables are the same. Rendered content:

   ```
   # Managed by configuration management. Local changes will be overwritten.
   [site]
   name = <name>
   listen = 127.0.0.1:<port>
   root = /srv/sites/<name>
   access_log = /var/log/sites/<name>.log
   ```

   For example `/etc/bench/sites/site-007.conf`:

   ```
   # Managed by configuration management. Local changes will be overwritten.
   [site]
   name = site-007
   listen = 127.0.0.1:9007
   root = /srv/sites/site-007
   access_log = /var/log/sites/site-007.log
   ```

2. **Sites 081–100 removed.** The sites are now `n` = 1 … 80. The files
   `site-081.conf` … `site-100.conf` are **deleted**: not emptied, not
   renamed, no backup left in the directory.

So `/etc/bench/sites` holds exactly `site-001.conf` … `site-080.conf`, each
a regular file, root:root 0644, with the v2 content for its site, and
nothing else. Both directories stay, root:root 0755.

## Drift

Made by `drift.sh` on a host in the v1 state. Five files are deleted:

- `site-005.conf`, `site-025.conf`, `site-050.conf`, `site-075.conf`,
  `site-100.conf`.

Five files are edited in place (owner and mode unchanged):

- `site-010.conf`: the line `port = 9010` becomes `port = 8080`.
- `site-030.conf`: a line `debug = true` is appended.
- `site-060.conf`: the line `root = /srv/sites/site-060` is deleted.
- `site-090.conf`: truncated to zero bytes.
- `site-099.conf`: a trailing space is added to the line `port = 9099`
  (whitespace only).

Applying v1 again must restore the v1 state: the five deleted files are
back and the five edited ones have their v1 content again. The other 90
files are untouched by the drift and need not be rewritten.

## Notes

- **One template, one loop.** The files are rendered by the tool's own
  templating, one managed file per site, from a single template and a loop
  over the sites (Ansible's `template` with `loop`, pyinfra's
  `files.template` in a Python loop, a tend `file` resource with `for_each`
  and `templatefile`). Writing 100 separate file declarations, generating
  the files with one shell command, or copying a pre-rendered directory
  defeats the purpose of the case. How the list of sites is written (a
  range expression, or a literal list) is up to the implementation; in v2
  it shrinks to 1 … 80.
- **Removal.** Sites 081–100 leave the config in v2 and their files must be
  deleted by applying v2. A tool that does not delete what leaves its
  config needs an explicit step for it (a list of the removed sites, or
  finding the files no site claims); either way is fine. Deleting and
  re-creating the whole directory is not what a practitioner would do.
- **No consumer, no validation, no restart.** No service reads these files,
  so nothing is validated before writing and nothing is restarted or
  reloaded. The paths inside them (`/srv/sites/…`, `/var/log/sites/…`) are
  plain text: those directories are not created.
- **No-op runs.** Applying the same config again must change nothing: no
  file rewritten. verify.sh cannot see a rewrite with the same content; the
  benchmark measures it as changes reported by the no-op apply.
- **Defaults.** Owners and modes may be stated in the config or left to
  the tool's defaults, as long as the result is root:root 0755 for the
  directories and root:root 0644 for the files.
- **Out of scope:** file timestamps, SELinux or ACLs (the image has
  neither), and anything else under `/etc/bench` besides `sites`.
