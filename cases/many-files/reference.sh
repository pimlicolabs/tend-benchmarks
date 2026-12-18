#!/usr/bin/env bash
# Sets up the many-files case's state imperatively (see spec.md). Usage: reference.sh v1|v2
# Runs on the target as root; v2 runs on a host in the v1 state.
set -eu

version=${1:-}
case "$version" in
  v1) last=100 ;;
  v2) last=80 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# render <n>: the content of site n's file for this version
render() {
  local name port
  printf -v name 'site-%03d' "$1"
  port=$((9000 + $1))
  if [ "$version" = v1 ]; then
    cat <<EOF
# Managed by configuration management. Local changes will be overwritten.
[site]
name = $name
port = $port
root = /srv/sites/$name
EOF
  else
    cat <<EOF
# Managed by configuration management. Local changes will be overwritten.
[site]
name = $name
listen = 127.0.0.1:$port
root = /srv/sites/$name
access_log = /var/log/sites/$name.log
EOF
  fi
}

dir=/etc/bench/sites
install -d -o root -g root -m 0755 /etc/bench "$dir"

# Each file is written only when its content differs.
for n in $(seq 1 "$last"); do
  printf -v f '%s/site-%03d.conf' "$dir" "$n"
  if ! render "$n" | cmp -s - "$f"; then
    render "$n" > "$f"
  fi
  chown root:root "$f"
  chmod 0644 "$f"
done

# The sites that left the config.
for n in $(seq $((last + 1)) 100); do
  printf -v f '%s/site-%03d.conf' "$dir" "$n"
  rm -f "$f"
done
