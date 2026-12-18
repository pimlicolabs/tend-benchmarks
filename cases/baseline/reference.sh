#!/usr/bin/env bash
# Sets up the baseline case's state imperatively (see spec.md). Usage: reference.sh v1|v2
# Runs on the target as root; v2 runs on a host in the v1 state.
set -eu

version=${1:-}
case "$version" in
  v1) tz=Europe/Berlin role=web max=200M install=(unzip zip iotop acl) remove=() ;;
  v2) tz=UTC role=api max=500M install=(unzip zip acl fail2ban) remove=(iotop) ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# Timezone: timedatectl sets the /etc/localtime link; Ubuntu keeps the name in
# /etc/timezone too, which timedatectl leaves alone.
timedatectl set-timezone "$tz"
printf '%s\n' "$tz" > /etc/timezone

export DEBIAN_FRONTEND=noninteractive
apt=(apt-get -q -y -o DPkg::Lock::Timeout=300)
"${apt[@]}" install "${install[@]}"
if [ ${#remove[@]} -gt 0 ]; then
  "${apt[@]}" remove "${remove[@]}"
fi
if [ "$version" = v2 ]; then
  systemctl enable --now fail2ban
fi

cat > /etc/motd <<MOTD
Welcome to $(uname -n).
Role: $role
This host is managed by configuration management. Local changes will be overwritten.
MOTD
chown root:root /etc/motd
chmod 0644 /etc/motd

# The drop-in is written, and journald restarted, only when its content changes.
install -d -o root -g root -m 0755 /etc/systemd/journald.conf.d
dropin=/etc/systemd/journald.conf.d/50-bench.conf
want=$(printf '[Journal]\nSystemMaxUse=%s\n' "$max")
if ! cmp -s "$dropin" <(printf '%s\n' "$want"); then
  printf '%s\n' "$want" > "$dropin"
  chown root:root "$dropin"
  chmod 0644 "$dropin"
  systemctl restart systemd-journald
fi
