#!/usr/bin/env bash
# Sets up the line-edits case's state imperatively (see spec.md). Usage: reference.sh v1|v2
# Runs on the target as root; v2 runs on a host in the v1 state.
set -eu

version=${1:-}
case "$version" in
  v1) entries=("10.0.0.10 db.internal" "10.0.0.11 cache.internal") app_env=production ;;
  v2) entries=("10.0.0.20 db.internal" "10.0.0.11 cache.internal") app_env=staging ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# update <path> <new content file>: rewrite the file in place (same inode,
# owner and mode) when the new content differs.
update() {
  if ! cmp -s "$1" "$2"; then cat "$2" > "$1"; fi
  rm -f "$2"
}

# /etc/hosts: the lines between the markers replaced, or the block appended
# at the end when the markers are not there.
begin='# BEGIN internal hosts' end='# END internal hosts'
new=$(mktemp)
if grep -qxF "$begin" /etc/hosts; then
  BODY=$(printf '%s\n' "${entries[@]}") awk -v b="$begin" -v e="$end" '
    $0 == b { print; print ENVIRON["BODY"]; skip = 1; next }
    $0 == e { skip = 0 }
    !skip { print }' /etc/hosts > "$new"
else
  { cat /etc/hosts; printf '%s\n' "$begin" "${entries[@]}" "$end"; } > "$new"
fi
update /etc/hosts "$new"

# /etc/environment: the APP_ENV line replaced, or appended.
new=$(mktemp)
if grep -q '^APP_ENV=' /etc/environment; then
  sed "s/^APP_ENV=.*/APP_ENV=$app_env/" /etc/environment > "$new"
else
  { cat /etc/environment; printf 'APP_ENV=%s\n' "$app_env"; } > "$new"
fi
update /etc/environment "$new"

# /etc/login.defs: the UMASK setting replaced in place.
new=$(mktemp)
sed 's/^UMASK[[:space:]].*/UMASK 027/' /etc/login.defs > "$new"
update /etc/login.defs "$new"
grep -qx 'UMASK 027' /etc/login.defs
