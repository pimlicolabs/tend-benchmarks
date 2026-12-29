# nginx-site

## Summary

One static site served by Ubuntu's nginx: a vhost rendered from a template
into `sites-available`, enabled by a symlink in `sites-enabled`, the
package's `default` site disabled, and static files under `/var/www/bench`.
Every configuration change is tested with `nginx -t` and goes live with a
reload, not a restart. v2 moves the site to port 8080 under a new name,
changes the page, adds a health file and removes `robots.txt`.

Every file below is a regular file with LF line endings, a final newline and
no trailing whitespace. The code blocks give file contents exactly, byte for
byte.

## v1

### Package and service

- Package `nginx` from Ubuntu's archive (24.04 "noble"), any version:
  installed.
- Service `nginx`: enabled (starts at boot) and running.

### Vhost

`/etc/nginx/sites-available/bench`: `root:root`, mode `0644`, rendered from
a template that lives in the implementation (Jinja2 for Ansible and pyinfra,
`templatefile` for tend). The template takes two variables and uses `port`
in both `listen` lines:

| variable      | v1                  |
|---------------|---------------------|
| `server_name` | `bench.example.com` |
| `port`        | `80`                |

Rendered content (4-space indentation; `$uri` is nginx syntax, literal text
in the template):

```nginx
server {
    listen 80;
    listen [::]:80;
    server_name bench.example.com;

    root /var/www/bench;
    index index.html;

    gzip on;

    location / {
        try_files $uri $uri/ =404;
    }
}
```

`/etc/nginx/sites-enabled/bench`: a symlink whose target is exactly the
absolute path `/etc/nginx/sites-available/bench` (not a relative link, not a
copy).

### Default site

- `/etc/nginx/sites-enabled/default` (the package's symlink) is absent.
- `/etc/nginx/sites-available/default` is left exactly as the package
  installed it: not deleted, not edited.
- `/etc/nginx/sites-enabled/` holds exactly one entry: `bench`.

### Static content

Static files, copied as they are (not templated).

`/var/www/bench`: directory, `root:root`, mode `0755`. It holds exactly
`index.html` and `robots.txt`.

`/var/www/bench/index.html`: `root:root`, mode `0644`:

```html
<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <title>bench</title>
  </head>
  <body>
    <h1>Hello from bench v1</h1>
  </body>
</html>
```

`/var/www/bench/robots.txt`: `root:root`, mode `0644` (the site is not
launched yet, so crawlers are kept out):

```text
User-agent: *
Disallow: /
```

### Validation and reload

- nginx is never reloaded or started onto a configuration that fails
  `nginx -t`. When the vhost or an entry of `sites-enabled` changes, the
  complete configuration is tested with `nginx -t` before nginx is reloaded;
  if the test fails, the run fails and nginx is not reloaded (it keeps
  serving the previous configuration). Validating the rendered vhost before
  it replaces the file (a validate hook that runs `nginx -t` with the new
  content in place) satisfies this too.
- A change to the vhost, to `sites-enabled/bench` or to
  `sites-enabled/default` **reloads** nginx (`systemctl reload nginx`); it
  never restarts it. A change to the static files reloads nothing. A run
  that changes none of them neither reloads nor restarts nginx. If nginx is
  not running, it is started.

### Observable result

- `nginx -t` passes.
- nginx listens on `0.0.0.0:80` and `[::]:80`, and on no other port.
- `GET http://127.0.0.1/` with `Host: bench.example.com`: status 200, body
  exactly `index.html`. Any other `Host`, and `http://[::1]/`, get the same
  page (no other site answers).
- `GET /robots.txt`: status 200, body exactly `robots.txt`.
- `GET /` with `Accept-Encoding: gzip` comes back with
  `Content-Encoding: gzip`.
- Every nginx worker process started after the vhost was last written (the
  running configuration is the one on disk).

## v2

v1's config, edited as follows. Everything not listed stays as in v1
(package, service, symlink, default site disabled, directory, owners and
modes, validation).

Vhost variables: `server_name` = `app.example.com`, `port` = `8080`. Only
the variable values change; the template stays as it is. Rendered:

```nginx
server {
    listen 8080;
    listen [::]:8080;
    server_name app.example.com;

    root /var/www/bench;
    index index.html;

    gzip on;

    location / {
        try_files $uri $uri/ =404;
    }
}
```

`/var/www/bench/index.html`, same owner and mode, new content:

```html
<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <title>bench</title>
  </head>
  <body>
    <h1>Hello from bench v2</h1>
  </body>
</html>
```

New `/var/www/bench/health`: `root:root`, mode `0644`, content `ok` and a
newline (3 bytes):

```text
ok
```

**Removed:** `/var/www/bench/robots.txt` (the site is launched). The file is
deleted, not emptied.

The vhost change reloads nginx, as in v1; nginx is not restarted.

Removals, all checked:

- `/var/www/bench` holds exactly `health` and `index.html`;
  `GET /robots.txt` returns 404.
- Nothing listens on port 80 (IPv4 or IPv6); nginx listens on
  `0.0.0.0:8080` and `[::]:8080` only.
- `bench.example.com` is gone from the vhost (its content is exact).

Observable result: `nginx -t` passes; `GET http://127.0.0.1:8080/` with
`Host: app.example.com` (or any other `Host`, or on `[::1]`) returns the v2
page, gzipped on request; `GET /health` returns 200 with body `ok\n`; the
nginx master process started before the vhost was last written and every
worker after it (a reload, not a restart).

## Drift

On a host in the v1 state:

```sh
rm /etc/nginx/sites-enabled/bench
systemctl stop nginx
```

Applying v1 again recreates the symlink and starts nginx (it is still
enabled; drift does not disable it), after `nginx -t` passes.

## Notes

- **How verify sees a reload.** It compares the vhost's mtime with the start
  times of the nginx processes (systemd's `MainPID` is the master; workers
  are its children). A reload replaces the workers and keeps the master; a
  restart replaces both. Every worker started after the vhost was last
  written, in v1 and v2. In v2 the master started before it: the v2 apply
  runs on a running v1 host, so a correct run only reloads. In v1 the master
  may be newer (the drift fix starts nginx), so a restart in v1 cannot be
  told apart from a start and is not checked; the requirement is the same.
  Implementations must not set file mtimes themselves.
- **Validation** cannot be observed in the end state; it is checked by
  reading the implementations. On Ubuntu 24.04 `systemctl reload nginx` fails
  when the new configuration has a syntax error, and nginx keeps the old one,
  but nginx's own message is then only in the journal. The spec asks for
  `nginx -t` before the reload, so that the run fails with that message and
  nginx is never asked to load a broken configuration.
- **Order.** The package creates `/etc/nginx/sites-available` and
  `sites-enabled`, and its install starts nginx with the default site, so a
  first deploy always ends with a reload.
- **Templates.** Each tool renders the same output from its own template
  syntax; the variable values live in the config (playbook vars, deploy.py,
  HCL), and v2 edits only them. `port` renders as a bare integer.
- **gzip.** Ubuntu's `/etc/nginx/nginx.conf` already has `gzip on;` in its
  `http` block; the vhost sets it again explicitly, as the brief asks.
  nginx.conf itself is not touched.
- **robots.txt** is not in the brief: its v2 had no removal of something v1
  created, so a pre-launch `robots.txt`, deleted at launch, was added.
- **Out of scope:** TLS and certificates, the firewall, DNS (the names are
  only `Host` headers), `nginx.conf` and its tuning, `/var/www/html`, log
  files and rotation, upgrading or purging nginx.
- One package install: a first apply takes well under a minute on an
  `s-1vcpu-2gb` droplet.
