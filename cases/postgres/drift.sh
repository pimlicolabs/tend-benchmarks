#!/usr/bin/env bash
# drift.sh: hand edits on a host in the v1 state (see spec.md, Drift).
set -euo pipefail

CONF=/etc/postgresql/16/main/conf.d/90-bench.conf

sed -i 's/^max_connections = .*/max_connections = 200/' "$CONF"
echo "work_mem = '64MB'" >>"$CONF"
systemctl stop postgresql
# The cluster stops with it, after systemctl has returned: wait until it is down.
systemctl stop postgresql@16-main
