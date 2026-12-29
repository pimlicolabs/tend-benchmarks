#!/usr/bin/env bash
# Hand edits after v1, on the hosts that case.json names under "drift":
#   drift.sh v1 NAME NAME:ADDRESS:ROLE...
# web-1: the site's page overwritten and nginx stopped.
# db-1: deploy's authorized_keys deleted.
set -euo pipefail
me=${2:?usage: drift.sh v1 NAME NAME:ADDRESS:ROLE...}

case $me in
  web-1)
    echo '<h1>down for maintenance</h1>' >/var/www/fleet/index.html
    systemctl stop nginx </dev/null
    ;;
  db-1)
    rm /home/deploy/.ssh/authorized_keys
    ;;
  *)
    echo "drift.sh: no hand edits for $me" >&2
    exit 2
    ;;
esac
