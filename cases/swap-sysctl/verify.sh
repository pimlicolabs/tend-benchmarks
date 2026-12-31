#!/usr/bin/env bash
# Checks the end state of the swap-sysctl case (see spec.md). Usage: verify.sh v1|v2
# Runs on the target as root. Prints "ok: <check>" or "FAIL: <check>" per
# check and exits non-zero when any check fails. Changes nothing.
set -u

version=${1:-}
case "$version" in
  v1) sysctls=(vm.swappiness=10 net.core.somaxconn=8192 fs.file-max=200000) nofile=65535 ;;
  v2) sysctls=(vm.swappiness=20 net.core.somaxconn=16384 fs.file-max=200000) nofile=131072 ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

SWAP=/swapfile
SWAP_BYTES=1073741824
SWAP_KIB=1048572  # what /proc/swaps reports: 1 GiB less the 4 KiB header page
SYSCTL=/etc/sysctl.d/90-bench.conf
LIMITS=/etc/security/limits.d/90-bench.conf
# Every parameter the case has ever set: none may be set by another boot file.
MANAGED=(vm.swappiness net.core.somaxconn fs.file-max)

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# expect <check> <expected> <actual>
expect() { if [ "$3" = "$2" ]; then ok "$1"; else fail "$1 (got: ${3:-nothing})"; fi; }
# type, owner:group and mode of a path, without following a symlink
meta() { stat -c '%F %U:%G %a' "$1" 2>/dev/null; }
oneline() { tr '\n' '|' <<<"$1" | sed 's/|$//'; }

# --- swap file ------------------------------------------------------------------
expect "$SWAP is a regular file root:root 0600" "regular file root:root 600" "$(meta "$SWAP")"
expect "$SWAP is $SWAP_BYTES bytes" "$SWAP_BYTES" "$(stat -c %s "$SWAP" 2>/dev/null)"
allocated=$(stat -c '%b %B' "$SWAP" 2>/dev/null | awk '{ print $1 * $2 }')
if [ -n "$allocated" ] && [ "$allocated" -ge "$SWAP_BYTES" ]; then
  ok "$SWAP is fully allocated (no holes)"
else
  fail "$SWAP is fully allocated (no holes) (allocated bytes: ${allocated:-?})"
fi
expect "$SWAP has a swap signature" SWAPSPACE2 \
  "$(dd if="$SWAP" bs=1 skip=4086 count=10 status=none 2>/dev/null | tr -d '\0')"

# /proc/swaps: Filename Type Size Used Priority, after a header line
expect "$SWAP is active swap of type file, $SWAP_KIB KiB" "$SWAP file $SWAP_KIB" \
  "$(awk -v f="$SWAP" 'NR > 1 && $1 == f { print $1, $2, $3 }' /proc/swaps)"
active=$(awk 'NR > 1 { print $1 }' /proc/swaps)
expect "$SWAP is the only active swap" "$SWAP" "$(oneline "$active")"

# /etc/fstab entries, comments and blank lines dropped, fields joined by one space
fstab=$(awk '!/^[ \t]*(#|$)/ { $1 = $1; print }' /etc/fstab 2>/dev/null)
expect "/etc/fstab has exactly one $SWAP entry: /swapfile none swap sw 0 0" \
  "/swapfile none swap sw 0 0" "$(oneline "$(awk -v f="$SWAP" '$1 == f' <<<"$fstab")")"
if awk '$2 == "/" { found = 1 } END { exit !found }' <<<"$fstab"; then
  ok "/etc/fstab keeps the root filesystem entry"
else
  fail "/etc/fstab keeps the root filesystem entry"
fi

# --- sysctl -----------------------------------------------------------------------
# Assignments in a sysctl.d file as key=value, one per line: comments and blank
# lines dropped, blanks around the key and value trimmed. A line that is not
# an assignment is printed as "?<line>" so that it fails the comparison.
assignments() {
  awk '
    /^[ \t]*([#;]|$)/ { next }
    {
      line = $0
      if ((i = index(line, "=")) == 0) { print "?" line; next }
      k = substr(line, 1, i - 1); v = substr(line, i + 1)
      gsub(/^[ \t]+|[ \t\r]+$/, "", k); gsub(/^[ \t]+|[ \t\r]+$/, "", v)
      print k "=" v
    }' "$1" 2>/dev/null
}

expect "$SYSCTL is a regular file root:root 0644" "regular file root:root 644" "$(meta "$SYSCTL")"
want=$(printf '%s\n' "${sysctls[@]}" | sort)
got=$(assignments "$SYSCTL" | sort)
expect "$SYSCTL sets exactly $(oneline "$want"), each once" "$(oneline "$want")" "$(oneline "$got")"

for kv in "${sysctls[@]}"; do
  key=${kv%%=*} value=${kv#*=}
  expect "$key is $value in the running kernel" "$value" "$(sysctl -n "$key" 2>/dev/null)"
done

# Every other file read at boot (systemd-sysctl's directories, and
# /etc/sysctl.conf, which Ubuntu reads through /etc/sysctl.d/99-sysctl.conf).
# Keys are normalized the way sysctl.d(5) allows them: a leading "-" dropped,
# "/" written as ".".
others=$(
  for f in /etc/sysctl.conf /etc/sysctl.d/*.conf /run/sysctl.d/*.conf \
           /usr/local/lib/sysctl.d/*.conf /usr/lib/sysctl.d/*.conf; do
    [ -f "$f" ] && [ "$(readlink -f "$f")" != "$SYSCTL" ] || continue
    assignments "$f" | awk -v f="$f" -F= '{ k = $1; sub(/^-/, "", k); gsub(/\//, ".", k); print f ": " k }'
  done
)
for key in "${MANAGED[@]}"; do
  where=$(awk -v k="$key" '$2 == k { print $1 }' <<<"$others" | tr -d ':' | sort -u)
  if [ -z "$where" ]; then
    ok "$key is set in no other sysctl file read at boot"
  else
    fail "$key is set in no other sysctl file read at boot (set in: $(oneline "$where"))"
  fi
done

# --- open-files limit ---------------------------------------------------------------
expect "$LIMITS is a regular file root:root 0644" "regular file root:root 644" "$(meta "$LIMITS")"
want=$(printf '%s\n' "* soft nofile $nofile" "* hard nofile $nofile" \
  "root soft nofile $nofile" "root hard nofile $nofile" | sort)
# Entries with comments (from "#" on) and blank lines dropped, fields joined by one space.
got=$(sed 's/#.*//' "$LIMITS" 2>/dev/null | awk 'NF { $1 = $1; print }' | sort)
expect "$LIMITS has exactly the soft and hard nofile $nofile entries for * and root" \
  "$(oneline "$want")" "$(oneline "$got")"

# A new session through pam_limits (the runuser PAM service has it).
for user in root nobody; do
  expect "a new session of $user gets soft and hard nofile $nofile" "$nofile $nofile" \
    "$(runuser -u "$user" -- sh -c 'echo "$(ulimit -Sn) $(ulimit -Hn)"' 2>/dev/null)"
done

exit "$failed"
