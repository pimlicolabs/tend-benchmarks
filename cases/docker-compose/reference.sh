#!/usr/bin/env bash
# reference.sh v1|v2: set up the docker-compose case imperatively (see
# spec.md). Proves the spec is achievable and that verify.sh accepts it; not
# benchmarked. v2 runs on a host in the v1 state.
set -euo pipefail

ver="${1:-}"
case "$ver" in
  v1) TAG=v1.10.4; PORT=8080 ;;
  v2) TAG=v1.11.0; PORT=8081 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

export DEBIAN_FRONTEND=noninteractive
apt_get() { apt-get -q -y -o DPkg::Lock::Timeout=300 "$@"; }

# Docker's signing key, downloaded and checked against the pinned SHA-256.
KEY=/etc/apt/keyrings/docker.asc
KEY_SHA256=1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$tmp/docker.asc"
echo "$KEY_SHA256  $tmp/docker.asc" | sha256sum -c --quiet
install -d -m 0755 /etc/apt/keyrings
install -m 0644 -o root -g root "$tmp/docker.asc" "$KEY"

cat >"$tmp/docker.sources" <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: $KEY
EOF
install -m 0644 -o root -g root "$tmp/docker.sources" /etc/apt/sources.list.d/docker.sources

apt_get update
apt_get install docker-ce docker-ce-cli containerd.io docker-compose-plugin
systemctl enable --now containerd.service docker.service

# The docker group comes with docker-ce.
id -u deploy >/dev/null 2>&1 || useradd --create-home --shell /bin/bash deploy
usermod -aG docker deploy

install -d -m 0755 -o root -g root /opt/whoami
cat >"$tmp/compose.yaml" <<EOF
name: whoami

services:
  whoami:
    image: traefik/whoami:$TAG
    restart: unless-stopped
    ports:
      - "$PORT:80"
EOF
# Write it only when it changes, as a configuration tool would.
cmp -s "$tmp/compose.yaml" /opt/whoami/compose.yaml ||
  install -m 0644 -o root -g root "$tmp/compose.yaml" /opt/whoami/compose.yaml

cd /opt/whoami
docker compose up -d --remove-orphans

if [ "$ver" = v2 ] && docker image inspect traefik/whoami:v1.10.4 >/dev/null 2>&1; then
  docker image rm traefik/whoami:v1.10.4
fi
