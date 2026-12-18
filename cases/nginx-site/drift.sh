#!/usr/bin/env bash
# drift.sh: hand edits on a host in the v1 state. Runs as root on the target.
set -eu
rm /etc/nginx/sites-enabled/bench
systemctl stop nginx
