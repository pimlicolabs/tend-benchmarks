#!/usr/bin/env bash
# Checks the end state of the line-edits case (see spec.md). Usage: verify.sh v1|v2
# Runs on the target as root. Prints "ok: <check>" or "FAIL: <check>" per
# check and exits non-zero when any check fails. Changes nothing.
set -u

version=${1:-}
case "$version" in
  v1) entries=("10.0.0.10 db.internal" "10.0.0.11 cache.internal") db=10.0.0.10 cache=10.0.0.11 app_env=production ;;
  v2) entries=("10.0.0.20 db.internal") db=10.0.0.20 cache="" app_env=staging ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

hosts=/etc/hosts env=/etc/environment defs=/etc/login.defs
begin='# BEGIN internal hosts'
end='# END internal hosts'
path_line='PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin"'
distro_umask=$'UMASK\t\t022'

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# lines joined with |, for messages
flat() { head -c 400 | tr '\n' '|'; }
# expect <check> <expected> <actual>
expect() { if [ "$3" = "$2" ]; then ok "$1"; else fail "$1 (got: $(printf '%s' "${3:-nothing}" | flat))"; fi; }
# type, owner:group and mode of a path, without following a symlink
meta() { stat -c '%F %U:%G %a' "$1" 2>/dev/null; }
# lines <line>...: the lines, each ending in a newline, then "." (so that
# command substitution keeps the trailing newlines; strip it with ${v%.})
lines() { printf '%s\n' "$@"; echo .; }
# same <check> <path> <content>: the file holds exactly <content>
same() {
  if [ -f "$2" ] && cmp -s "$2" <(printf '%s' "$3"); then ok "$1"
  else fail "$1 (diff: $(diff <(printf '%s' "$3") "$2" 2>&1 | flat))"; fi
}

# /etc/hosts as cloud-init wrote it at first boot: its template rendered with
# the host's name, as cc_update_etc_hosts does (byte-identical on the image).
image_hosts() {
  python3 -I -c '
import sys
from cloudinit import templater
h = sys.argv[1]
sys.stdout.write(templater.render_from_file("/etc/cloud/templates/hosts.debian.tmpl", {"hostname": h, "fqdn": h}))
' "$(uname -n)" </dev/null
}
# the file without the block, markers included
without_block() {
  awk -v b="$begin" -v e="$end" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "$1"
}
# the lines between the markers
block_body() {
  awk -v b="$begin" -v e="$end" '$0 == e { inside = 0 } inside { print } $0 == b { inside = 1 }' "$1"
}
# the first address getent finds for a name
resolve() { timeout 10 getent hosts "$1" | awk '{ print $1; exit }'; }

# A name missing from /etc/hosts falls through to DNS, and systemd-resolved
# answers it from its own copy of /etc/hosts, which it re-reads at most every
# 2 s. Let a fresh edit age past that, so a fast apply is not judged by a
# stale copy.
age=$(( $(date +%s) - $(stat -c %Y "$hosts") ))
if [ "$age" -lt 3 ]; then sleep $(( 3 - age )); fi

for f in "$hosts" "$env" "$defs"; do
  expect "$f is a regular file root:root 0644" "regular file root:root 644" "$(meta "$f")"
done

# /etc/hosts: the image's content, then the block at the end.
expect "$hosts has one '$begin' line and one '$end' line" "1 1" \
  "$(grep -cxF "$begin" "$hosts") $(grep -cxF "$end" "$hosts")"
expect "the block holds exactly: $(IFS='|'; echo "${entries[*]}")" \
  "$(printf '%s\n' "${entries[@]}")" "$(block_body "$hosts")"
image=$(image_hosts && echo .)
image=${image%.}
if [ -n "$image" ]; then
  if cmp -s <(without_block "$hosts") <(printf '%s' "$image"); then
    ok "the rest of $hosts is the image's content, unchanged"
  else
    fail "the rest of $hosts is the image's content, unchanged (diff: $(diff <(printf '%s' "$image") <(without_block "$hosts") | flat))"
  fi
  block=$(lines "$begin" "${entries[@]}" "$end")
  same "$hosts is the image's content followed by the block" "$hosts" "$image${block%.}"
else
  fail "render cloud-init's template of $hosts"
fi
expect "db.internal resolves to $db" "$db" "$(resolve db.internal)"
if [ -n "$cache" ]; then
  expect "cache.internal resolves to $cache" "$cache" "$(resolve cache.internal)"
else
  expect "no line of $hosts mentions cache.internal" 0 "$(grep -c 'cache\.internal' "$hosts")"
  expect "cache.internal does not resolve" "" "$(resolve cache.internal)"
  expect "no line of $hosts holds 10.0.0.10" 0 "$(grep -cF '10.0.0.10' "$hosts")"
fi

# /etc/environment: the PATH line, then APP_ENV.
expect "$env has one APP_ENV line: APP_ENV=$app_env" "APP_ENV=$app_env" "$(grep '^APP_ENV=' "$env")"
content=$(lines "$path_line" "APP_ENV=$app_env")
same "$env is the PATH line followed by APP_ENV=$app_env" "$env" "${content%.}"
if [ "$version" = v2 ]; then
  expect "no APP_ENV=production line in $env" 0 "$(grep -cx 'APP_ENV=production' "$env")"
fi

# /etc/login.defs: the package's file with only the UMASK line changed. Put
# the distribution's line back in place of UMASK 027: the result must have the
# md5 dpkg recorded for the conffile, which proves the edit was made in place.
expect "$defs has one UMASK line: UMASK 027" "UMASK 027" "$(grep -E '^UMASK[[:space:]]' "$defs")"
conffile=$(dpkg-query -W -f='${Conffiles}\n' login 2>/dev/null | awk '$1 == "/etc/login.defs" { print $2 }')
restored=$(awk -v d="$distro_umask" '$0 == "UMASK 027" { print d; next } { print }' "$defs" | md5sum | cut -d' ' -f1)
expect "the rest of $defs is the login package's file, unchanged (md5 $conffile)" "$conffile" "$restored"

# A new login session sees both: pam_env reads /etc/environment, pam_umask
# reads UMASK from /etc/login.defs.
session=$(su -l root -c 'printf "%s %s\n" "$(umask)" "${APP_ENV-unset}"' </dev/null 2>&1 | tail -n 1)
expect "a login session gets umask 0027 and APP_ENV=$app_env" "0027 $app_env" "$session"

exit "$failed"
