#!/usr/bin/env bash
# verify.sh v1|v2: checks the firewall end state (spec.md). Runs as root on
# the target, changes nothing, prints one ok:/FAIL: line per check.
set -u

# Expected rules, as `ufw status verbose` lists them (columns squeezed to one
# space) and as the live ufw-user-input / ufw6-user-input chains hold them.
case ${1:-} in
  v1)
    saved=(
      "22/tcp ALLOW IN Anywhere"
      "80/tcp ALLOW IN Anywhere"
      "443/tcp ALLOW IN Anywhere"
      "22/tcp (v6) ALLOW IN Anywhere (v6)"
      "80/tcp (v6) ALLOW IN Anywhere (v6)"
      "443/tcp (v6) ALLOW IN Anywhere (v6)"
    )
    live4=(
      "-A ufw-user-input -p tcp -m tcp --dport 22 -j ACCEPT"
      "-A ufw-user-input -p tcp -m tcp --dport 80 -j ACCEPT"
      "-A ufw-user-input -p tcp -m tcp --dport 443 -j ACCEPT"
    )
    live6=(
      "-A ufw6-user-input -p tcp -m tcp --dport 22 -j ACCEPT"
      "-A ufw6-user-input -p tcp -m tcp --dport 80 -j ACCEPT"
      "-A ufw6-user-input -p tcp -m tcp --dport 443 -j ACCEPT"
    )
    ;;
  v2)
    saved=(
      "22/tcp ALLOW IN Anywhere"
      "443/tcp ALLOW IN Anywhere"
      "8443/tcp ALLOW IN 10.0.0.0/8"
      "22/tcp (v6) ALLOW IN Anywhere (v6)"
      "443/tcp (v6) ALLOW IN Anywhere (v6)"
    )
    live4=(
      "-A ufw-user-input -p tcp -m tcp --dport 22 -j ACCEPT"
      "-A ufw-user-input -p tcp -m tcp --dport 443 -j ACCEPT"
      "-A ufw-user-input -s 10.0.0.0/8 -p tcp -m tcp --dport 8443 -j ACCEPT"
    )
    live6=(
      "-A ufw6-user-input -p tcp -m tcp --dport 22 -j ACCEPT"
      "-A ufw6-user-input -p tcp -m tcp --dport 443 -j ACCEPT"
    )
    ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac
v=$1

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
check() { # check WHAT COMMAND...: ok when the command succeeds
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$what"; else fail "$what"; fi
}

# same_set WHAT ACTUAL EXPECTED...: every expected line is in ACTUAL (one
# check each) and ACTUAL holds no other line.
same_set() {
  local what=$1 actual=$2 line e found extra=0
  shift 2
  for e in "$@"; do
    if grep -qxF -- "$e" <<<"$actual"; then ok "$what: $e"; else fail "$what: $e"; fi
  done
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    found=0
    for e in "$@"; do [ "$line" = "$e" ] && { found=1; break; }; done
    [ "$found" = 1 ] || { fail "$what: unexpected: $line"; extra=1; }
  done <<<"$actual"
  [ "$extra" = 1 ] || ok "$what: nothing else"
}

# --- package and enablement -------------------------------------------------
check "ufw is installed" \
  test "$(dpkg-query -W -f='${db:Status-Status}' ufw 2>/dev/null)" = installed

status=$(ufw status verbose 2>&1)
check "ufw is active (ufw status: Status: active)" grep -qx 'Status: active' <<<"$status"
check "ufw is enabled at boot (ENABLED=yes in /etc/ufw/ufw.conf)" \
  grep -qx 'ENABLED=yes' /etc/ufw/ufw.conf
check "ufw.service is enabled" test "$(systemctl is-enabled ufw 2>/dev/null)" = enabled

# --- default policies, saved and live ---------------------------------------
check 'default incoming deny (DEFAULT_INPUT_POLICY="DROP" in /etc/default/ufw)' \
  grep -qx 'DEFAULT_INPUT_POLICY="DROP"' /etc/default/ufw
check 'default outgoing allow (DEFAULT_OUTPUT_POLICY="ACCEPT" in /etc/default/ufw)' \
  grep -qx 'DEFAULT_OUTPUT_POLICY="ACCEPT"' /etc/default/ufw
check "IPv6 rules on (IPV6=yes in /etc/default/ufw)" grep -qx 'IPV6=yes' /etc/default/ufw
for t in iptables ip6tables; do
  check "live $t policy: -P INPUT DROP" test "$($t -S INPUT 2>/dev/null | head -n1)" = "-P INPUT DROP"
  check "live $t policy: -P OUTPUT ACCEPT" test "$($t -S OUTPUT 2>/dev/null | head -n1)" = "-P OUTPUT ACCEPT"
done

# --- rules, saved (ufw status lists /etc/ufw/user*.rules) and live -----------
saved_rules=$(awk 'p && NF { $1 = $1; print } /^--/ { p = 1 }' <<<"$status")
same_set "saved rule (ufw status)" "$saved_rules" "${saved[@]}"
same_set "live IPv4 rule" "$(iptables -S ufw-user-input 2>/dev/null | grep '^-A ')" "${live4[@]}"
same_set "live IPv6 rule" "$(ip6tables -S ufw6-user-input 2>/dev/null | grep '^-A ')" "${live6[@]}"

# --- v2 removals, spelled out ------------------------------------------------
if [ "$v" = v2 ]; then
  check "80/tcp is no longer allowed (saved, IPv4 and IPv6)" \
    test -z "$(grep -E '^80(/tcp)? ' <<<"$saved_rules")"
  check "80/tcp is no longer allowed (live, IPv4 and IPv6)" \
    test -z "$( { iptables -S ufw-user-input; ip6tables -S ufw6-user-input; } 2>/dev/null | grep -E -- '--dport 80( |$)')"
  check "8443/tcp is open to 10.0.0.0/8 only (no other source, no IPv6 rule)" \
    test "$(grep -E '^8443' <<<"$saved_rules")" = "8443/tcp ALLOW IN 10.0.0.0/8"
fi

# --- ssh -----------------------------------------------------------------------
check "sshd listens on port 22" test -n "$(ss -Htln 'sport = :22')"

exit $failed
