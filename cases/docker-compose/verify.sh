#!/usr/bin/env bash
# verify.sh v1|v2: check the docker-compose case's end state (see spec.md).
# Read-only. Runs docker commands only while docker.service is active, so it
# never starts the daemon through socket activation.
set -u

ver="${1:-}"
case "$ver" in
  v1) TAG=v1.10.4; PORT=8080 ;;
  v2) TAG=v1.11.0; PORT=8081 ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac
IMAGE="traefik/whoami:$TAG"
OLD_IMAGE="traefik/whoami:v1.10.4"
OLD_PORT=8080
KEY=/etc/apt/keyrings/docker.asc
KEY_SHA256=1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570
SOURCES=/etc/apt/sources.list.d/docker.sources
DIR=/opt/whoami
COMPOSE=$DIR/compose.yaml

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# check WHAT COMMAND...: ok if the command succeeds
check() {
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$what"; else fail "$what"; fi
}
# is WHAT ACTUAL EXPECTED: ok if equal; shows the actual value otherwise
is() {
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (got '$2', want '$3')"; fi
}
# meta PATH: "owner:group mode type", e.g. "root:root 644 regular file"
meta() { stat -c '%U:%G %a %F' "$1" 2>/dev/null || echo missing; }

codename=$(. /etc/os-release && echo "$VERSION_CODENAME")
arch=$(dpkg --print-architecture)

# --- apt repository -------------------------------------------------------

is "$KEY is root:root 0644" "$(meta "$KEY")" "root:root 644 regular file"
is "$KEY is Docker's pinned key" "$(sha256sum "$KEY" 2>/dev/null | cut -d' ' -f1)" "$KEY_SHA256"

is "$SOURCES is root:root 0644" "$(meta "$SOURCES")" "root:root 644 regular file"
# The stanza's fields, normalized to "Name: value" and sorted; X-Repolib-Name
# is allowed. Continuation lines and a second stanza do not match.
sources_fields() {
  grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$SOURCES" 2>/dev/null \
    | grep -iv '^X-Repolib-Name:' \
    | sed -E 's/^([^:[:space:]]+):[[:space:]]*/\1: /; s/[[:space:]]+$//' \
    | LC_ALL=C sort
}
want_fields=$(LC_ALL=C sort <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $codename
Components: stable
Architectures: $arch
Signed-By: $KEY
EOF
)
if [ "$(sources_fields)" = "$want_fields" ]; then
  ok "$SOURCES has exactly the deb822 fields of the spec"
else
  fail "$SOURCES fields: got [$(sources_fields | paste -sd '|')], want [$(paste -sd '|' <<<"$want_fields")]"
fi

# The files apt reads sources from.
others=$( { ls /etc/apt/sources.list 2>/dev/null
            find /etc/apt/sources.list.d -maxdepth 1 -type f \( -name '*.list' -o -name '*.sources' \) 2>/dev/null; } \
          | grep -vx "$SOURCES" | xargs -r grep -lsF download.docker.com | paste -sd ' ')
is "no other apt source mentions download.docker.com" "$others" ""

check "apt knows Docker's repository (apt-cache policy docker-ce)" \
  bash -c "apt-cache policy docker-ce 2>/dev/null | grep -qF 'https://download.docker.com/linux/ubuntu $codename/stable'"

# --- packages and services ------------------------------------------------

for p in docker-ce docker-ce-cli containerd.io docker-compose-plugin; do
  is "package $p installed" "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" "installed"
done
for u in docker.service containerd.service; do
  is "$u enabled" "$(systemctl is-enabled "$u" 2>/dev/null)" "enabled"
  is "$u active" "$(systemctl is-active "$u" 2>/dev/null)" "active"
done

# --- the deploy user ------------------------------------------------------

if pw=$(getent passwd deploy); then
  IFS=: read -r _ _ uid _ _ home shell <<<"$pw"
  check "deploy is a regular account (uid $uid >= 1000)" test "$uid" -ge 1000 -a "$uid" -lt 60000
  is "deploy's home" "$home" "/home/deploy"
  is "deploy's shell" "$shell" "/bin/bash"
  is "deploy's primary group" "$(id -gn deploy 2>/dev/null)" "deploy"
  is "deploy's groups" "$(id -Gn deploy 2>/dev/null | tr ' ' '\n' | LC_ALL=C sort | paste -sd ' ')" "deploy docker"
else
  fail "user deploy exists"
fi
is "/home/deploy is deploy:deploy 0750" "$(meta /home/deploy)" "deploy:deploy 750 directory"
gid=$(getent group docker | cut -d: -f3)
check "group docker is a system group (gid ${gid:-missing} < 1000)" test -n "$gid" -a "${gid:-1000}" -lt 1000

# --- the compose project --------------------------------------------------

is "$DIR is root:root 0755" "$(meta "$DIR")" "root:root 755 directory"
is "$COMPOSE is root:root 0644" "$(meta "$COMPOSE")" "root:root 644 regular file"
expected_compose() {
  cat <<EOF
name: whoami

services:
  whoami:
    image: $IMAGE
    restart: unless-stopped
    ports:
      - "$PORT:80"
EOF
}
check "$COMPOSE has the $ver content" cmp -s "$COMPOSE" <(expected_compose)

check "no systemd unit mentions $DIR" bash -c "! grep -rlsF '$DIR' /etc/systemd/system"

if [ "$(systemctl is-active docker.service 2>/dev/null)" != active ]; then
  fail "docker.service is not active: container checks skipped"
else
  check "deploy can use docker (runuser -u deploy -- docker ps)" runuser -u deploy -- docker ps -q

  ids=$(docker ps -aq --no-trunc --filter label=com.docker.compose.project=whoami 2>/dev/null)
  n=$(grep -c . <<<"$ids")
  if [ "$n" != 1 ]; then
    fail "exactly one container in project whoami (found $n)"
  else
    c=$ids
    ok "exactly one container in project whoami"
    insp() { docker inspect -f "$1" "$c" 2>/dev/null; }
    is "container name" "$(insp '{{.Name}}')" "/whoami-whoami-1"
    is "container running" "$(insp '{{.State.Status}}')" "running"
    is "label com.docker.compose.service" "$(insp '{{index .Config.Labels "com.docker.compose.service"}}')" "whoami"
    is "label com.docker.compose.project.working_dir" \
      "$(insp '{{index .Config.Labels "com.docker.compose.project.working_dir"}}')" "$DIR"
    is "label com.docker.compose.project.config_files" \
      "$(insp '{{index .Config.Labels "com.docker.compose.project.config_files"}}')" "$COMPOSE"
    is "container image" "$(insp '{{.Config.Image}}')" "$IMAGE"
    img_id=$(docker image inspect -f '{{.Id}}' "$IMAGE" 2>/dev/null)
    if [ -n "$img_id" ] && [ "$(insp '{{.Image}}')" = "$img_id" ]; then
      ok "container runs the image $IMAGE names"
    else
      fail "container runs the image $IMAGE names (container $(insp '{{.Image}}'), tag ${img_id:-missing})"
    fi
    is "restart policy" "$(insp '{{.HostConfig.RestartPolicy.Name}}')" "unless-stopped"

    # docker port: "80/tcp -> 0.0.0.0:8080", one line per address
    ports=$(docker port "$c" 2>/dev/null | sed -E 's/^([^ ]+) -> .*:([0-9]+)$/\1 \2/' | LC_ALL=C sort -u | paste -sd ' ')
    is "published ports (container host)" "$ports" "80/tcp $PORT"

    # restart on change: created no earlier than the compose file's mtime (ns)
    created_ns=$(date -d "$(insp '{{.Created}}')" +%s%N 2>/dev/null || echo 0)
    mtime_ns=$(stat -c %.9Y "$COMPOSE" 2>/dev/null | tr -d .)
    if [ -n "$mtime_ns" ] && [ "$created_ns" -ge "$mtime_ns" ]; then
      ok "container created after $COMPOSE last changed"
    else
      fail "container created after $COMPOSE last changed (created ${created_ns}ns, file ${mtime_ns:-missing}ns)"
    fi

    hostname=$(insp '{{.Config.Hostname}}')
    body=$(curl -fsS --max-time 5 "http://127.0.0.1:$PORT/" 2>/dev/null | tr -d '\r')
    check "http://127.0.0.1:$PORT/ answers with the container's hostname" \
      grep -qxF "Hostname: $hostname" <<<"$body"
  fi

  if [ "$ver" = v2 ]; then
    check "image $OLD_IMAGE available for rollback" docker image inspect "$OLD_IMAGE"
  fi
fi

if [ "$ver" = v2 ]; then
  is "nothing listens on port $OLD_PORT" "$(ss -Hltn "sport = :$OLD_PORT" 2>/dev/null)" ""
fi

exit "$failed"
