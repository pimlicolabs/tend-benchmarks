#!/usr/bin/env bash
# Plain-bash reference for case binary-service: reference.sh v1|v2
# (v2 runs on a host in the v1 state).
set -euo pipefail

case "${1:-}" in
  v1)
    VER=1.12.1
    SHA=b51d8a76aa2a9156a55d501aca6276fae09e262259a5e4e831d2c2222f084e63
    ARGS="--web.listen-address=:9100 --collector.systemd"
    OLD=""
    ;;
  v2)
    VER=1.13.1
    SHA=5c00c5234f1ee45900b25539a5a0ab82146a098c15c16a4ec3bc855b597a6477
    ARGS="--web.listen-address=:9200"
    OLD=1.12.1
    ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

NAME=node_exporter-$VER.linux-amd64
URL=https://github.com/prometheus/node_exporter/releases/download/v$VER/$NAME.tar.gz
DIR=/opt/node_exporter
TARBALL=$DIR/$NAME.tar.gz
BIN=/usr/local/bin/node_exporter
UNIT=/etc/systemd/system/node_exporter.service
restart=no

# System user
getent group node_exporter >/dev/null || groupadd --system node_exporter
id node_exporter >/dev/null 2>&1 ||
  useradd --system --gid node_exporter --no-create-home --home-dir /nonexistent \
    --shell /usr/sbin/nologin node_exporter

# Release tarball, verified before use
install -d -o root -g root -m 0755 "$DIR"
if ! echo "$SHA  $TARBALL" | sha256sum --check --status 2>/dev/null; then
  curl -fsSL --retry 3 -o "$TARBALL.part" "$URL"
  echo "$SHA  $TARBALL.part" | sha256sum --check --status
  mv -f "$TARBALL.part" "$TARBALL"
fi
chown root:root "$TARBALL"
chmod 0644 "$TARBALL"

# Binary: a new file renamed over the old one, so a running copy is not touched
new=$(mktemp /usr/local/bin/.node_exporter.XXXXXX)
tar -xzOf "$TARBALL" "$NAME/node_exporter" >"$new"
if cmp -s "$new" "$BIN"; then
  rm -f "$new"
else
  chmod 0755 "$new"
  mv -f "$new" "$BIN"
  restart=yes
fi
chown root:root "$BIN"
chmod 0755 "$BIN"

# Unit
unit=$(cat <<UNIT
[Unit]
Description=Prometheus Node Exporter
Documentation=https://github.com/prometheus/node_exporter
Wants=network-online.target
After=network-online.target

[Service]
Type=exec
User=node_exporter
Group=node_exporter
ExecStart=$BIN $ARGS
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
)
if ! printf '%s\n' "$unit" | cmp -s - "$UNIT"; then
  printf '%s\n' "$unit" >"$UNIT.new"
  chmod 0644 "$UNIT.new"
  mv -f "$UNIT.new" "$UNIT"
  systemctl daemon-reload
  restart=yes
fi
chown root:root "$UNIT"
chmod 0644 "$UNIT"

systemctl enable --quiet node_exporter.service
if [ "$restart" = yes ]; then
  systemctl restart node_exporter.service
else
  systemctl start node_exporter.service
fi

# The previous version's download
if [ -n "$OLD" ]; then
  rm -rf "$DIR/node_exporter-$OLD.linux-amd64.tar.gz" "$DIR/node_exporter-$OLD.linux-amd64"
fi
