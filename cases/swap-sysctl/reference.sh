#!/usr/bin/env bash
# Sets up the swap-sysctl case's state imperatively (see spec.md). Usage: reference.sh v1|v2
# Runs on the target as root; v2 runs on a host in the v1 state.
set -eu

version=${1:-}
case "$version" in
  v1) sysctls=(vm.swappiness=10 net.core.somaxconn=8192 fs.file-max=200000) nofile=65535 ;;
  v2) sysctls=(vm.swappiness=20 net.core.somaxconn=16384 fs.file-max=200000) nofile=131072 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# Swap file: created and formatted once, turned on whenever it is off.
if [ ! -e /swapfile ]; then
  (umask 077 && fallocate -l 1G /swapfile)
  mkswap /swapfile
fi
chown root:root /swapfile
chmod 0600 /swapfile
if ! awk 'NR > 1 { print $1 }' /proc/swaps | grep -qx /swapfile; then
  swapon /swapfile
fi
if ! grep -qE '^[[:space:]]*/swapfile[[:space:]]' /etc/fstab; then
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# Kernel parameters: the file, then its values loaded into the running kernel
# on every run, so that a value changed by hand is set back.
conf=/etc/sysctl.d/90-bench.conf
for kv in "${sysctls[@]}"; do
  printf '%s = %s\n' "${kv%%=*}" "${kv#*=}"
done > "$conf"
chown root:root "$conf"
chmod 0644 "$conf"
sysctl -p "$conf"

# Open-files limit for every user; "*" does not cover root.
limits=/etc/security/limits.d/90-bench.conf
cat > "$limits" <<LIMITS
* soft nofile $nofile
* hard nofile $nofile
root soft nofile $nofile
root hard nofile $nofile
LIMITS
chown root:root "$limits"
chmod 0644 "$limits"
