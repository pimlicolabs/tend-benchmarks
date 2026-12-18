#!/usr/bin/env bash
# Checks the end state of the baseline case (see spec.md). Usage: verify.sh v1|v2
# Runs on the target as root. Prints "ok: <check>" or "FAIL: <check>" per
# check and exits non-zero when any check fails. Changes nothing.
set -u

version=${1:-}
case "$version" in
  v1) tz=Europe/Berlin role=web max=200M installed=(unzip zip iotop acl) absent=() ;;
  v2) tz=UTC role=api max=500M installed=(unzip zip acl fail2ban) absent=(iotop) ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# expect <check> <expected> <actual>
expect() { if [ "$3" = "$2" ]; then ok "$1"; else fail "$1 (got: ${3:-nothing})"; fi; }
# type, owner:group and mode of a path, without following a symlink
meta() { stat -c '%F %U:%G %a' "$1" 2>/dev/null; }
# has_content <path> <content>: the file holds exactly <content> plus a final newline
has_content() { [ -f "$1" ] && cmp -s "$1" <(printf '%s\n' "$2"); }
# content <check> <path> <content>
content() {
  if has_content "$2" "$3"; then ok "$1"
  else fail "$1 (got: $(head -c 120 "$2" 2>/dev/null | tr '\n' '|'))"; fi
}
pkg_status() { dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null; }

# Timezone: the /etc/localtime link, the name in /etc/timezone, systemd's view.
link=$(readlink /etc/localtime 2>/dev/null)
case "$link" in
  "/usr/share/zoneinfo/$tz" | "../usr/share/zoneinfo/$tz") ok "/etc/localtime links to zoneinfo/$tz" ;;
  *) fail "/etc/localtime links to zoneinfo/$tz (got: ${link:-not a symlink})" ;;
esac
expect "/etc/timezone is a regular file root:root 0644" "regular file root:root 644" "$(meta /etc/timezone)"
content "/etc/timezone says $tz" /etc/timezone "$tz"
expect "timedatectl reports timezone $tz" "$tz" "$(timedatectl show -p Timezone --value 2>/dev/null)"

# Packages.
for p in "${installed[@]}"; do
  expect "package $p installed" installed "$(pkg_status "$p")"
done
for p in "${absent[@]}"; do
  s=$(pkg_status "$p")
  if [ "$s" != installed ]; then ok "package $p not installed"; else fail "package $p not installed (got: $s)"; fi
done

# /etc/motd, rendered with the host's own hostname and the role.
expect "/etc/motd is a regular file root:root 0644" "regular file root:root 644" "$(meta /etc/motd)"
content "/etc/motd rendered for $(uname -n) with role $role" /etc/motd "Welcome to $(uname -n).
Role: $role
This host is managed by configuration management. Local changes will be overwritten."

# journald drop-in, and journald restarted after it was last written.
dir=/etc/systemd/journald.conf.d
dropin=$dir/50-bench.conf
expect "$dir is a directory root:root 0755" "directory root:root 755" "$(meta "$dir")"
expect "$dropin is a regular file root:root 0644" "regular file root:root 644" "$(meta "$dropin")"
content "$dropin sets SystemMaxUse=$max" "$dropin" "[Journal]
SystemMaxUse=$max"
expect "systemd-journald is active" active "$(systemctl is-active systemd-journald 2>/dev/null)"
# Both in microseconds since the epoch.
started=$(busctl get-property org.freedesktop.systemd1 \
  /org/freedesktop/systemd1/unit/systemd_2djournald_2eservice \
  org.freedesktop.systemd1.Unit ActiveEnterTimestamp 2>/dev/null | awk '{print $2}')
written=$(date -r "$dropin" +%s%6N 2>/dev/null)
if [ -n "$started" ] && [ -n "$written" ] && [ "$started" -gt "$written" ]; then
  ok "systemd-journald restarted after $dropin was written"
else
  fail "systemd-journald restarted after $dropin was written (started: ${started:-?}, written: ${written:-?})"
fi

# v2: fail2ban running with the package's configuration.
if [ "$version" = v2 ]; then
  expect "fail2ban enabled" enabled "$(systemctl is-enabled fail2ban 2>/dev/null)"
  expect "fail2ban active" active "$(systemctl is-active fail2ban 2>/dev/null)"
  pong=""
  for _ in 1 2 3 4 5; do
    pong=$(timeout 5 fail2ban-client ping 2>/dev/null) && break
    sleep 1
  done
  expect "fail2ban answers ping" "Server replied: pong" "$pong"
fi

exit "$failed"
