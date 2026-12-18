#!/usr/bin/env bash
# Hand edits on a host in the v1 state (see spec.md): the db.internal entry in
# /etc/hosts pointed at another address, and the distribution's UMASK line of
# /etc/login.defs put back. sed -i keeps each file's owner and mode.
set -eu
sed -i 's/^10\.0\.0\.10 db\.internal$/10.0.0.99 db.internal/' /etc/hosts
grep -qx '10.0.0.99 db.internal' /etc/hosts
sed -i 's/^UMASK 027$/UMASK\t\t022/' /etc/login.defs
grep -qx $'UMASK\t\t022' /etc/login.defs
