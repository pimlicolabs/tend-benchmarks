#!/bin/bash
# verify.sh v1|v2: check the cron-logrotate end state described in spec.md.
# Read-only; runs on the target as root.
set -u

version=${1:-}
case $version in
  v1) backup_schedule='30 2 * * *'; rotate=14 ;;
  v2) backup_schedule='15 3 * * *'; rotate=30 ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

BACKUP_CMD=/usr/local/bin/backup-etc
CLEANUP_CMD='find /tmp -xdev -type f -mtime +7 -delete'
# sha256 of cases/cron-logrotate/files/backup-etc
BACKUP_SHA256=ffc73a61cdbfa8bf6e3b14e5b6530197a3d0e42a99c5e588d6b8d63fd08863f5
POLICY=/etc/logrotate.d/bench-app

failed=0
ok() { echo "ok: $*"; }
fail() { echo "FAIL: $*"; failed=1; }
check() { # check <what> <command...>
  local what=$1; shift
  if "$@"; then ok "$what"; else fail "$what"; fi
}

regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
meta_is() { [ "$(stat -c '%U:%G %a' "$1" 2>/dev/null)" = "$2" ]; }
file_is() { regular "$1" && meta_is "$1" "$2"; }       # file_is <path> "<user>:<group> <mode>"
dir_is() { [ -d "$1" ] && [ ! -L "$1" ] && meta_is "$1" "$2"; }
sha256_is() { regular "$1" && [ "$(sha256sum < "$1" | cut -d' ' -f1)" = "$2" ]; }
content_is() { regular "$1" && cmp -s "$1" <(printf '%s\n' "$2"); }
cron_running() { systemctl is-enabled --quiet cron && systemctl is-active --quiet cron; }
logrotate_accepts() {
  local out
  out=$(logrotate --debug --state /dev/null "$1" 2>&1) && ! grep -qi '^error' <<<"$out"
}

# --- cron (preinstalled; a precondition for the jobs to run) ------------------
check "cron is enabled and running" cron_running

# --- the script -----------------------------------------------------------------
check "$BACKUP_CMD is a regular file, root:root 0755" file_is "$BACKUP_CMD" 'root:root 755'
check "$BACKUP_CMD has the content of files/backup-etc" sha256_is "$BACKUP_CMD" "$BACKUP_SHA256"

# --- jobs -------------------------------------------------------------------------
# Every job in root's crontab and in /etc/cron.d, one per line:
#   <schedule> TAB <user> TAB <command> TAB <source>
# Nicknames are normalized (@hourly -> "0 * * * *") and runs of blanks become
# one space. A /etc/cron.d file that cron would not read has the source
# "ignored:<path>".
parse() { # parse <lines carry a user field: 0|1> <source>
  awk -v sys="$1" -v src="$2" '
    BEGIN {
      nick["@hourly"] = "0 * * * *"; nick["@daily"] = "0 0 * * *"
      nick["@midnight"] = "0 0 * * *"; nick["@weekly"] = "0 0 * * 0"
      nick["@monthly"] = "0 0 1 * *"; nick["@yearly"] = "0 0 1 1 *"
      nick["@annually"] = "0 0 1 1 *"
    }
    { sub(/^[ \t]+/, ""); sub(/[ \t\r]+$/, "") }
    !/^[0-9*@]/ { next }  # blank, comment or environment line
    {
      n = split($0, f, /[ \t]+/)
      if (f[1] ~ /^@/) { s = (f[1] in nick) ? nick[f[1]] : f[1]; i = 2 }
      else { s = f[1] " " f[2] " " f[3] " " f[4] " " f[5]; i = 6 }
      if (sys) { u = f[i]; i++ } else u = "root"
      c = f[i]; for (i++; i <= n; i++) c = c " " f[i]
      printf "%s\t%s\t%s\t%s\n", s, u, c, src
    }'
}

cron_reads() { # would cron read this /etc/cron.d file? (see cron(8) on Debian)
  local f=$1
  [[ ${f##*/} =~ ^[A-Za-z0-9_-]+$ ]] && [ -f "$f" ] &&
    [ "$(stat -L -c %u "$f")" = 0 ] &&
    (( (8#$(stat -L -c %a "$f") & 8#022) == 0 )) &&
    [ -z "$(tail -c 1 "$f")" ]
}

jobs=$(
  crontab -l -u root 2>/dev/null | parse 0 crontab
  for f in /etc/cron.d/*; do
    [ -f "$f" ] || continue
    if cron_reads "$f"; then parse 1 "$f" < "$f"; else parse 1 "ignored:$f" < "$f"; fi
  done
)
active=$(awk -F'\t' '$4 !~ /^ignored:/' <<<"$jobs")
ignored=$(awk -F'\t' '$4 ~ /^ignored:/' <<<"$jobs")

entries() { awk -F'\t' -v s="$1" 'index($3, s)' <<<"$active"; }  # entries <command substring>
show() { [ -z "$1" ] || awk -F'\t' 'BEGIN { printf ":" } { printf " [%s: %s | %s | %s]", $4, $1, $2, $3 }' <<<"$1"; }

job_once() { # job_once <name> <command substring> <schedule> <command>
  local found count
  found=$(entries "$2")
  count=$(grep -c . <<<"$found")
  if [ "$count" = 1 ] && [ "$(cut -f1-3 <<<"$found")" = "$3"$'\t'root$'\t'"$4" ]; then
    ok "$1: exactly one entry, '$3' as root: $4"
  else
    fail "$1: want exactly one entry, '$3' as root: $4; found $count$(show "$found")"
  fi
}

job_once backup-etc backup-etc "$backup_schedule" "$BACKUP_CMD"
if [ "$version" = v1 ]; then
  job_once cleanup-tmp 'find /tmp' '0 * * * *' "$CLEANUP_CMD"
else
  found=$(entries 'find /tmp')
  check "cleanup-tmp removed: no entry runs it$(show "$found")" [ -z "$found" ]
fi

stray=$(awk -F'\t' 'index($3, "backup-etc") || index($3, "find /tmp")' <<<"$ignored")
check "no job sits in a /etc/cron.d file cron ignores (dot in the name, wrong owner or mode, no final newline)$(show "$stray")" \
  [ -z "$stray" ]

for f in $(awk -F'\t' '$4 != "crontab" && (index($3, "backup-etc") || index($3, "find /tmp")) { print $4 }' <<<"$active" | sort -u); do
  check "$f is root:root 0644" file_is "$f" 'root:root 644'
done

leftovers=$(for f in /etc/cron.d/*; do
  cron_reads "$f" && ! grep -qE '^[[:space:]]*[0-9*@]' "$f" && echo "$f"
done)
check "no /etc/cron.d file is left without a job${leftovers:+: }$(echo $leftovers)" [ -z "$leftovers" ]

# --- log directory --------------------------------------------------------------
check "/var/log/bench-app is a directory, www-data:adm 0750" dir_is /var/log/bench-app 'www-data:adm 750'

# --- logrotate policy -------------------------------------------------------------
want=$(cat <<EOF
/var/log/bench-app/*.log {
    daily
    rotate $rotate
    compress
    missingok
    notifempty
    create 0640 www-data adm
}
EOF
)
check "$POLICY is a regular file, root:root 0644" file_is "$POLICY" 'root:root 644'
check "$POLICY has the exact content (rotate $rotate)" content_is "$POLICY" "$want"
check "logrotate accepts $POLICY" logrotate_accepts "$POLICY"

exit $failed
