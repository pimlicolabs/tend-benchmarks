#!/usr/bin/env bash
# Hand edits on a host in the v1 state (see spec.md, Drift): five site files
# deleted and five edited in place. Fails if a file it expects is missing.
set -eu
cd /etc/bench/sites

rm site-005.conf site-025.conf site-050.conf site-075.conf site-100.conf

sed -i 's/^port = 9010$/port = 8080/' site-010.conf
echo 'debug = true' >> site-030.conf
sed -i '/^root = \/srv\/sites\/site-060$/d' site-060.conf
: > site-090.conf
sed -i 's/^port = 9099$/port = 9099 /' site-099.conf
