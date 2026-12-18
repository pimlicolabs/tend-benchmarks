#!/usr/bin/env bash
# Plain-bash reference for case git-deploy: reference.sh v1|v2
# (v2 runs on a host in the v1 state).
set -euo pipefail

case "${1:-}" in
  v1) PORT=8000 PIN="" ;;
  v2) PORT=8001 PIN=a30c19e3f13765a3b48829788bc1cb8b4e95cee4 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

URL=https://github.com/octocat/Spoon-Knife
DIR=/srv/app
UNIT=/etc/systemd/system/spoon.service
umask 022
cd /
restart=no

# Run a command as app, in its home (the checkout), with its own environment
as_app() { (cd "$DIR" && runuser -u app -- env HOME="$DIR" USER=app LOGNAME=app "$@"); }

# Package
dpkg-query -W -f='${Status}' git 2>/dev/null | grep -q 'install ok installed' ||
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q git >/dev/null

# User, whose home is the checkout (not created: it must be empty for the clone)
getent group app >/dev/null || groupadd --system app
id app >/dev/null 2>&1 ||
  useradd --system --gid app --home-dir "$DIR" --no-create-home --shell /usr/sbin/nologin app

# App directory, then the checkout in it, as app
install -d -o app -g app -m 0755 "$DIR"
[ -d "$DIR/.git" ] || as_app git clone --quiet --branch main "$URL" "$DIR"
if [ -z "$PIN" ]; then
  as_app git fetch --quiet origin
  as_app git checkout --quiet -B main origin/main
else
  as_app git cat-file -e "$PIN^{commit}" 2>/dev/null || as_app git fetch --quiet origin "$PIN"
  as_app git checkout --quiet --detach "$PIN"
fi

# Build, when REVISION does not hold the checked-out commit
if [ "$(cat "$DIR/REVISION" 2>/dev/null)" != "$(as_app git rev-parse HEAD)" ]; then
  as_app sh -c 'git rev-parse HEAD > REVISION'
  restart=yes
fi

# Unit
unit=$(cat <<UNIT
[Unit]
Description=Spoon-Knife static site
After=network.target

[Service]
Type=exec
User=app
Group=app
ExecStart=/usr/bin/python3 -m http.server $PORT --directory $DIR
Restart=on-failure
RestartSec=2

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

systemctl enable --quiet spoon.service
if [ "$restart" = yes ]; then
  systemctl restart spoon.service
else
  systemctl start spoon.service
fi
