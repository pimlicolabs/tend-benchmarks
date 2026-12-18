#!/usr/bin/env bash
# reference.sh v1|v2: produce the postgres case's state imperatively (see spec.md).
set -euo pipefail

V=${1:?usage: reference.sh v1|v2}
case $V in
  v1) MAXC=50; NET=10.0.0.0/8; OLD_NET= ;;
  v2) MAXC=80; NET=192.168.0.0/16; OLD_NET=10.0.0.0/8 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# BENCH_DB_PASSWORD as the harness sets it (sudo does not pass it on).
PASSWORD=bench-Secret-1
ETC=/etc/postgresql/16/main
CONF=$ETC/conf.d/90-bench.conf
HBA=$ETC/pg_hba.conf

if ! dpkg-query -W -f='${Status}' postgresql 2>/dev/null | grep -qx 'install ok installed'; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q postgresql >/dev/null
fi

# The drop-in: restart when it changes.
restart=no
tmp=$(mktemp)
printf "listen_addresses = '*'\nmax_connections = %s\n" "$MAXC" >"$tmp"
if ! cmp -s "$tmp" "$CONF"; then
  install -o postgres -g postgres -m 0644 "$tmp" "$CONF"
  restart=yes
fi
rm -f "$tmp"

# pg_hba.conf: reload when it changes.
reload=no
if [ -n "$OLD_NET" ] && grep -qxF "host appdb app $OLD_NET scram-sha-256" "$HBA"; then
  sed -i "\\|^host appdb app $OLD_NET scram-sha-256\$|d" "$HBA"
  reload=yes
fi
if ! grep -qxF "host appdb app $NET scram-sha-256" "$HBA"; then
  echo "host appdb app $NET scram-sha-256" >>"$HBA"
  reload=yes
fi

systemctl enable --quiet postgresql
if [ $restart = yes ]; then
  systemctl restart postgresql
else
  systemctl start postgresql
  [ $reload = no ] || systemctl reload postgresql
fi

# Role and databases. The password goes in as a psql variable, never echoed.
dbs=appdb
[ "$V" = v1 ] || dbs="appdb analytics"
{
  echo "SELECT 'CREATE ROLE app' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app') \\gexec"
  echo "ALTER ROLE app LOGIN PASSWORD :'pw';"
  for db in $dbs; do
    echo "SELECT 'CREATE DATABASE $db OWNER app' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$db') \\gexec"
  done
} | (cd / && runuser -u postgres -- psql -Xq -v ON_ERROR_STOP=1 -v pw="$PASSWORD" -d postgres)
