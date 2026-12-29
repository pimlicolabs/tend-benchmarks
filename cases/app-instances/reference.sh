#!/usr/bin/env bash
# Plain-bash reference for case app-instances: reference.sh v1|v2
# (v2 runs on a host in the v1 state).
set -euo pipefail

version=${1:-}
case "$version" in
  v1) RESTART_LINE="" ;;
  v2) RESTART_LINE="Restart=always" ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# put PATH OWNER MODE: make PATH hold stdin's content, as a new file renamed
# over the old one. Sets wrote=yes when the content was not there already.
put() {
  wrote=no
  cat >"$1.new"
  if cmp -s "$1.new" "$1"; then
    rm -f "$1.new"
  else
    mv -f "$1.new" "$1"
    wrote=yes
  fi
  chown "$2" "$1"
  chmod "$3" "$1"
}

unit_text() {  # unit_text NAME
  cat <<UNIT
[Unit]
Description=Instance $1
After=network.target

[Service]
Type=exec
User=svc-$1
Group=svc-$1
EnvironmentFile=/etc/instances/$1.env
ExecStart=/usr/bin/python3 -m http.server \$PORT --directory /srv/$1
${RESTART_LINE:+$RESTART_LINE
}
[Install]
WantedBy=multi-user.target
UNIT
}

instance() {  # instance NAME PORT MESSAGE
  local name=$1 port=$2 message=$3
  local user=svc-$name svc=instance-$name.service restart=no

  getent group "$user" >/dev/null || groupadd --system "$user"
  getent passwd "$user" >/dev/null ||
    useradd --system --gid "$user" --home-dir /nonexistent --no-create-home \
      --shell /usr/sbin/nologin "$user"

  install -d -o "$user" -g "$user" -m 0755 "/srv/$name"
  put "/srv/$name/index.html" "$user:$user" 0644 <<<"$message"

  put "/etc/instances/$name.env" root:root 0644 <<<"PORT=$port"
  [ "$wrote" = no ] || restart=yes
  put "/etc/systemd/system/$svc" root:root 0644 < <(unit_text "$name")
  if [ "$wrote" = yes ]; then
    systemctl daemon-reload
    restart=yes
  fi

  systemctl enable --quiet "$svc"
  if [ "$restart" = yes ]; then systemctl restart "$svc"; else systemctl start "$svc"; fi
}

remove_instance() {  # remove_instance NAME
  local name=$1
  local user=svc-$name svc=instance-$name.service
  # the service first: userdel refuses a user that still runs a process
  if [ -e "/etc/systemd/system/$svc" ]; then
    systemctl disable --quiet --now "$svc"
    rm -f "/etc/systemd/system/$svc"
    systemctl daemon-reload
  fi
  rm -rf "/etc/instances/$name.env" "/srv/$name"
  # userdel deletes the user's own group with it
  if getent passwd "$user" >/dev/null; then userdel "$user"; fi
  if getent group "$user" >/dev/null; then groupdel "$user"; fi
}

install -d -o root -g root -m 0755 /etc/instances

case "$version" in
  v1)
    instance alpha 8081 "Welcome to alpha"
    instance beta 8082 "Beta is for testing"
    instance gamma 8083 "Gamma, first edition"
    ;;
  v2)
    remove_instance beta
    instance alpha 8081 "Welcome to alpha"
    instance gamma 8093 "Gamma, second edition"
    instance delta 8084 "Delta has just opened"
    ;;
esac
