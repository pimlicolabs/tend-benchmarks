#!/usr/bin/env bash
# verify.sh v1|v2: check the postgres case's end state (see spec.md).
# Runs on the target as root; prints "ok: ..." or "FAIL: ..." per check.
set -u

V=${1:?usage: verify.sh v1|v2}
case $V in
  v1) MAXC=50; NET=10.0.0.0; MASK=255.0.0.0; CIDR=10.0.0.0/8 ;;
  v2) MAXC=80; NET=192.168.0.0; MASK=255.255.0.0; CIDR=192.168.0.0/16 ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

# BENCH_DB_PASSWORD as the harness sets it (sudo does not pass it on).
PASSWORD=bench-Secret-1
ETC=/etc/postgresql/16/main
CONF=$ETC/conf.d/90-bench.conf
HBA=$ETC/pg_hba.conf

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
check() { # check <what> <command...>
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$what"; else fail "$what"; fi
}
eq() { [ "$1" = "$2" ]; }
later() { [ -n "$1" ] && [ -n "$2" ] && awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 > b + 0) }'; }

# A query as the postgres superuser, over the local socket.
q() { (cd / && runuser -u postgres -- psql -XAtq -v ON_ERROR_STOP=1 -d postgres -c "$1") 2>/dev/null; }
# A query as app, over TCP, with the password.
app_q() { # app_q <host> <db> <sql>
  (cd / && PGPASSWORD=$PASSWORD PGCONNECT_TIMEOUT=5 psql -XAtq -w \
    "host=$1 port=5432 dbname=$2 user=app" -c "$3") 2>&1
}

# Package and cluster
installed() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -qx 'install ok installed'; }
check "package postgresql installed" installed postgresql
check "package postgresql-16 installed" installed postgresql-16
ver=$(dpkg-query -W -f='${Version}' postgresql-16 2>/dev/null)
check "postgresql-16 is Ubuntu's build ($ver)" grep -q ubuntu <<<"$ver"
check "no apt.postgresql.org repository" \
  bash -c '! grep -rqs apt.postgresql.org /etc/apt/sources.list /etc/apt/sources.list.d'
check "exactly one cluster, 16/main on port 5432, online" \
  eq "$(pg_lsclusters -h 2>/dev/null | awk '{print $1, $2, $3, $4}')" "16 main 5432 online"
check "server version 16" eq "$(q 'show server_version_num' | cut -c1-2)" 16

# Service
check "postgresql enabled" eq "$(systemctl is-enabled postgresql 2>/dev/null)" enabled
check "postgresql active" systemctl is-active --quiet postgresql
check "postgresql@16-main active" systemctl is-active --quiet postgresql@16-main

# Drop-in: exact content, owner, mode; restarted onto it
check "$CONF is a regular file" test -f "$CONF" -a ! -L "$CONF"
check "$CONF owned postgres:postgres, mode 0644" \
  eq "$(stat -c '%U:%G %a' "$CONF" 2>/dev/null)" "postgres:postgres 644"
check "$CONF content (max_connections = $MAXC)" \
  cmp -s "$CONF" <(printf "listen_addresses = '*'\nmax_connections = %s\n" "$MAXC")
check "running max_connections = $MAXC" eq "$(q 'show max_connections')" "$MAXC"
check "running listen_addresses = *" eq "$(q 'show listen_addresses')" '*'
listening=$(ss -Hltn 'sport = :5432' 2>/dev/null | awk '{print $4}')
check "listening on 0.0.0.0:5432" grep -qx '0.0.0.0:5432' <<<"$listening"
check "listening on [::]:5432" grep -qx '\[::\]:5432' <<<"$listening"
check "server started after $CONF last changed" \
  later "$(q 'select extract(epoch from pg_postmaster_start_time())')" "$(stat -c %.9Y "$CONF" 2>/dev/null)"
check "no errors in the configuration files" \
  eq "$(q 'select count(*) from pg_file_settings where error is not null')" 0

# pg_hba.conf: the distribution's seven rules plus ours, nothing else; reloaded
check "$HBA owned postgres:postgres, mode 0640" \
  eq "$(stat -c '%U:%G %a' "$HBA" 2>/dev/null)" "postgres:postgres 640"
rules=$(q "select type, array_to_string(database, ','), array_to_string(user_name, ','),
                  coalesce(address, ''), coalesce(netmask, ''), auth_method
           from pg_hba_file_rules where error is null" | sort)
dist_rules=$(sort <<'EOF'
local|all|postgres|||peer
local|all|all|||peer
host|all|all|127.0.0.1|255.255.255.255|scram-sha-256
host|all|all|::1|ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff|scram-sha-256
local|replication|all|||peer
host|replication|all|127.0.0.1|255.255.255.255|scram-sha-256
host|replication|all|::1|ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff|scram-sha-256
EOF
)
ours="host|appdb|app|$NET|$MASK|scram-sha-256"
check "pg_hba.conf has no errors" \
  eq "$(q 'select count(*) from pg_hba_file_rules where error is not null')" 0
check "pg_hba.conf keeps the distribution's seven rules" \
  eq "$(comm -12 <(echo "$dist_rules") <(echo "$rules"))" "$dist_rules"
check "pg_hba.conf rule: host appdb app $CIDR scram-sha-256, exactly once" \
  eq "$(grep -cxF "$ours" <<<"$rules")" 1
check "pg_hba.conf has no other rules" \
  eq "$rules" "$(sort <<<"$dist_rules"$'\n'"$ours")"
if [ "$V" = v2 ]; then
  check "pg_hba.conf rule for 10.0.0.0/8 removed" eq "$(grep -c '|10\.0\.0\.0|' <<<"$rules")" 0
fi
check "server loaded pg_hba.conf after it last changed" \
  later "$(q 'select extract(epoch from pg_conf_load_time())')" "$(stat -c %.9Y "$HBA" 2>/dev/null)"

# Role and databases
check "role app: login, not superuser/createdb/createrole/replication/bypassrls" \
  eq "$(q "select concat_ws(',', rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls)
           from pg_roles where rolname = 'app'")" "t,f,f,f,f,f"
check "role app's password is stored as SCRAM-SHA-256" \
  eq "$(q "select rolpassword like 'SCRAM-SHA-256\$%' from pg_authid where rolname = 'app'")" t
check "database appdb owned by app" \
  eq "$(q "select pg_get_userbyid(datdba) from pg_database where datname = 'appdb'")" app
check "app logs in to appdb with the password at 127.0.0.1" \
  eq "$(app_q 127.0.0.1 appdb 'select current_user')" app
if [ "$V" = v2 ]; then
  check "database analytics owned by app" \
    eq "$(q "select pg_get_userbyid(datdba) from pg_database where datname = 'analytics'")" app
  check "app logs in to analytics with the password at 127.0.0.1" \
    eq "$(app_q 127.0.0.1 analytics 'select current_user')" app
fi

# The 10/8 rule as the running server applies it, from the host's own 10.x address
addr=$(ip -4 -o addr show scope global | awk '{ sub(/\/.*/, "", $4); print $4 }' | grep -m1 '^10\.')
if [ -z "$addr" ]; then
  fail "the host has a 10.x address to test the pg_hba rule from"
elif [ "$V" = v1 ]; then
  check "app logs in to appdb from $addr (rule 10.0.0.0/8)" \
    eq "$(app_q "$addr" appdb 'select current_user')" app
else
  check "app is rejected for appdb from $addr (no pg_hba.conf entry)" \
    grep -q 'no pg_hba.conf entry' <<<"$(app_q "$addr" appdb 'select current_user')"
fi

exit $failed
