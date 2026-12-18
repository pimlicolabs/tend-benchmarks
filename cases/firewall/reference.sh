#!/usr/bin/env bash
# reference.sh v1|v2: produces the firewall state (spec.md) with plain ufw
# commands. Runs as root; v2 runs on a host in the v1 state.
set -euo pipefail

case ${1:-} in
  v1|v2) v=$1 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

if [ "$(dpkg-query -W -f='${db:Status-Status}' ufw 2>/dev/null)" != installed ]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q ufw
fi

# ssh first: ufw ships with incoming DROP, so enabling it without this rule
# would refuse every new ssh connection. ufw takes rules while inactive.
ufw allow 22/tcp

defaults=$(cat /etc/default/ufw)
grep -qx 'DEFAULT_INPUT_POLICY="DROP"' <<<"$defaults" || ufw default deny incoming
grep -qx 'DEFAULT_OUTPUT_POLICY="ACCEPT"' <<<"$defaults" || ufw default allow outgoing

ufw allow 443/tcp
if [ "$v" = v1 ]; then
  ufw allow 80/tcp
  ufw delete allow proto tcp from 10.0.0.0/8 to any port 8443
else
  ufw allow proto tcp from 10.0.0.0/8 to any port 8443
  ufw delete allow 80/tcp
fi

status=$(ufw status)
grep -qx 'Status: active' <<<"$status" || ufw --force enable
