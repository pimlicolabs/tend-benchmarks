# docker-compose

## Summary

Docker Engine installed from Docker's own apt repository, whose signing key
is pinned and kept in `/etc/apt/keyrings`, a `deploy` user who may use
Docker, and a one-service compose project, `traefik/whoami` at a pinned tag
on host port 8080, kept running and brought back after a reboot. v2 bumps
the tag and moves the app to port 8081, which recreates the container, and
removes the image v1 pulled.

## v1

### Docker's apt repository

1. **Signing key** `/etc/apt/keyrings/docker.asc`: a regular file, owner
   `root`, group `root`, mode `0644`, content byte for byte Docker's
   ASCII-armored release key, the case input
   `cases/docker-compose/files/docker.asc`. It is the key Docker publishes at
   `https://download.docker.com/linux/ubuntu/gpg`, with SHA-256
   `1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570`
   (fingerprint `9DC8 5822 9FC7 DD38 854A  E2D8 8D81 803C 0EBF CD88`).
   The key must be pinned: either install the copy from the case input, or
   download it and verify that SHA-256 before using it. Trusting whatever the
   URL serves on the day of the apply is not allowed. `/etc/apt/keyrings`
   already exists on the image (root:root 0755).

2. **Source** `/etc/apt/sources.list.d/docker.sources`: a regular file,
   owner `root`, group `root`, mode `0644`, one deb822 stanza. This is the
   canonical rendering, which is also Docker's documented one:

   ```
   Types: deb
   URIs: https://download.docker.com/linux/ubuntu
   Suites: noble
   Components: stable
   Architectures: amd64
   Signed-By: /etc/apt/keyrings/docker.asc
   ```

   `Suites` is the host's release codename and `Architectures` its dpkg
   architecture. Both may come from facts, and on the benchmark's targets
   they render as `noble` and `amd64`. The stanza must have exactly these
   six fields with these values, one line each. Field order does not
   matter. The one other field allowed is `X-Repolib-Name` (with any
   value), which Ansible's `deb822_repository` writes. The key goes in
   the keyring file, not inline in `Signed-By`.

3. **No other source** for Docker: no other file apt reads sources from
   (`/etc/apt/sources.list`, and `*.list` or `*.sources` in
   `/etc/apt/sources.list.d/`) mentions `download.docker.com`. In
   particular, there is no one-line `docker.list` next to it.

4. The package lists are refreshed after the source is added, so apt knows
   the repository: `apt-cache policy docker-ce` lists
   `https://download.docker.com/linux/ubuntu noble/stable`.

### Packages and services

5. **Packages** installed from that repository: `docker-ce`, `docker-ce-cli`,
   `containerd.io` and `docker-compose-plugin`. None is pinned to a
   version: the current one when applied is installed, and later upgrades
   are not drift. Packages apt pulls in with them (recommends such as
   `docker-buildx-plugin` and `docker-ce-rootless-extras`) are neither
   required nor forbidden.

6. **Services** `docker.service` and `containerd.service`: enabled (start at
   boot) and active.

### The deploy user

7. **User `deploy`**: a regular account, not a system account (UID 1000 or
   above), primary group `deploy` (created with it), home `/home/deploy`,
   login shell `/bin/bash`. No password is set; the password and the
   shadow entry are not checked.

8. **Home** `/home/deploy`: a directory, owner `deploy`, group `deploy`, mode
   `0750` (what `useradd --create-home` makes on Ubuntu 24.04). What is inside
   it (skeleton files) is not checked.

9. **Groups**: `deploy` is in exactly two groups, its own `deploy` and
   `docker`. The `docker` group is the system group (GID below 1000) that
   the `docker-ce` package creates. The config does not create it, so the
   user is added to it after the package is installed. With the
   membership, `deploy` can use the daemon:
   `runuser -u deploy -- docker ps` succeeds.

### The compose project

10. **Project directory** `/opt/whoami`: a directory, owner `root`, group
    `root`, mode `0755`.

11. **Compose file** `/opt/whoami/compose.yaml`: a regular file, owner
    `root`, group `root`, mode `0644`, with exactly this content (2-space
    indent, a newline at the end, nothing else):

    ```yaml
    name: whoami

    services:
      whoami:
        image: traefik/whoami:v1.10.4
        restart: unless-stopped
        ports:
          - "8080:80"
    ```

    The image tag and the host port may come from template variables. The
    file renders exactly as shown.

12. **The project is up**, run from that file with Docker Compose (`docker
    compose up` from `/opt/whoami`, or a tool's compose module, which runs
    the same thing):
    - exactly one container, counting stopped ones, carries the label
      `com.docker.compose.project=whoami`;
    - it is named `whoami-whoami-1` and is running;
    - its labels say `com.docker.compose.service=whoami`,
      `com.docker.compose.project.working_dir=/opt/whoami` and
      `com.docker.compose.project.config_files=/opt/whoami/compose.yaml`;
    - its image is `traefik/whoami:v1.10.4`, and the image it runs is the
      one that tag names on the host;
    - its restart policy is `unless-stopped`;
    - it publishes container port `80/tcp` on host port `8080` (all
      addresses) and nothing else.

13. **The container matches the current file**: it was created after
    `compose.yaml` last changed (the container's `Created` time is not
    earlier than the file's mtime). Bringing the project up after the file
    changes is this case's "restart on change". The file is written only
    when its content changes, as every tool's file primitive does. Touching
    an unchanged file would make the running container look stale.

14. **It answers**: `curl http://127.0.0.1:8080/` returns HTTP 200 with a
    body that contains the line `Hostname: <the container's hostname>`
    (whoami prints its hostname, which is the container's short ID).

15. **Kept running, and back after a reboot**: this comes from the restart
    policy and the enabled `docker.service`, and from nothing else. No
    systemd unit runs or mentions the project: no file under
    `/etc/systemd/system` contains `/opt/whoami`.

## v2

Applied to a host in the v1 state. Changes:

1. `/opt/whoami/compose.yaml` has exactly this content (same owner, group
   and mode):

   ```yaml
   name: whoami

   services:
     whoami:
       image: traefik/whoami:v1.11.0
       restart: unless-stopped
       ports:
         - "8081:80"
   ```

2. **The container is recreated** from the new file: there is still exactly
   one container in the project, `whoami-whoami-1`, running
   `traefik/whoami:v1.11.0`, publishing `80/tcp` on host port `8081` only,
   with restart policy `unless-stopped`, created after the new file's mtime.
   A restart of the old container is not enough. Compose recreates it
   because its image and ports changed.

3. `curl http://127.0.0.1:8081/` returns HTTP 200 with the container's
   `Hostname:` line.

4. **Removed:** nothing listens on host port `8080` any more.

5. **Removed:** the v1 image. `traefik/whoami:v1.10.4` was pulled by v1 and
   is no longer used, so it is deleted from the host:
   `docker image inspect traefik/whoami:v1.10.4` fails.

Unchanged from v1: the key, the source, the packages and services, the
`deploy` user and its groups, the project directory, and no systemd unit for
the project.

## Drift

`drift.sh` takes the project down by hand: `docker compose down` in
`/opt/whoami`, which removes the container and the project's network. The
compose file and the image stay.

Applying v1 again must bring the project back: a new `whoami-whoami-1`,
created after the file's mtime, answering on port 8080.

## Notes

- **Order matters.** The key and the source must exist before the lists are
  refreshed. The lists must be refreshed before the packages are installed.
  The package must be installed before `deploy` joins `docker`, and the
  compose file must be written before the project is brought up.
- **Compose decides what to recreate.** Bring the project up when the file
  changed or when the project is not running; an apply that finds the file
  unchanged and the container running leaves the container alone (no
  recreate, no restart). Bringing it up with `--remove-orphans` is allowed
  but not required: the project has one service in both versions.
- **No validation step** is required before writing the compose file or
  the source: their content is fixed by this spec. Docker Compose reads the
  file when it brings the project up, and a broken file fails the apply.
- **Pinned and unpinned.** The image tags are pinned (both are multi-arch
  indexes on Docker Hub, published January and March 2025:
  `v1.10.4` is
  `sha256:1699d99cb4b9acc17f74ca670b3d8d0b7ba27c948b3445f0593b58ebece92f04`
  and `v1.11.0` is
  `sha256:200689790a0a0ea48ca45992e0450bc26ccab5307375b41c84dfc4f2475937ab`).
  Pinning by digest is not required. The Docker packages are not pinned.
- **Preinstalled, not managed:** `ca-certificates`, `curl`, `gnupg` and the
  `/etc/apt/keyrings` directory come with the image. No distribution Docker
  packages (`docker.io`, `containerd`, `podman-docker`) are installed on it,
  so there is nothing to remove first.
- **Out of scope:** `/etc/docker/daemon.json` and log rotation for
  containers, the `docker.socket` unit, registry login (Docker Hub allows
  100 anonymous pulls an hour per address, far more than one scenario
  makes), firewalling the published port (Docker opens it through its own
  iptables rules), IPv6, and the `deploy` user's password, ssh keys and
  skeleton files.
- `verify.sh` runs `docker` commands only while `docker.service` is active,
  so that it never starts the daemon through `docker.socket`.
