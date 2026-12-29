#!/usr/bin/env bash
# Checks the fleet-roles end state on one host of the fleet:
#   verify.sh v1|v2 NAME NAME:ADDRESS:ROLE...
# NAME is this host; the other arguments are every host of the fleet, as
# hosts.json has them for that version. Prints one line per check, "ok: ..."
# or "FAIL: ...", and exits non-zero when any check fails. Runs as root and
# changes nothing.
set -uo pipefail
usage() { echo "usage: verify.sh v1|v2 NAME NAME:ADDRESS:ROLE..." >&2; exit 2; }

version=${1:-}
me=${2:-}
(($# >= 3)) || usage
shift 2

DEPLOY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMsxtAoC4lmDrEihVi5VHbmnw4/DgidO41LX4Sqth9xP deploy@workstation'
CAROL='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE9ZxiKDhJCUzV06uI4O7ate6kPKFgeWjbp+vLO0TvXZ carol@workstation'

declare -A keys
case $version in
  v1) users=(deploy); keys=([deploy]="$DEPLOY"); maxmemory=64mb; maxmemory_bytes=67108864 ;;
  v2) users=(deploy carol); keys=([deploy]="$DEPLOY" [carol]="$CAROL"); maxmemory=128mb; maxmemory_bytes=134217728 ;;
  *) usage ;;
esac

declare -A address role
names=()
db=
for h in "$@"; do
  IFS=: read -r n a r <<<"$h"
  [[ -n $n && -n $a && -n $r ]] || usage
  names+=("$n")
  address[$n]=$a
  role[$n]=$r
  [[ $r == db ]] && db=$a
done
[[ -n ${role[$me]:-} && -n $db ]] || usage
my_address=${address[$me]}
my_role=${role[$me]}

failed=0
check() {  # check WHAT COMMAND...: one line for COMMAND's exit status
  local what=$1; shift
  if "$@" </dev/null >/dev/null 2>&1; then
    echo "ok: $what"
  else
    echo "FAIL: $what"
    failed=1
  fi
}

# is PATH "TYPE OWNER GROUP MODE": the path itself (not a symlink's target)
is() { [[ $(stat -c '%F %U %G %a' "$1" 2>/dev/null) == "$2" ]]; }
check_holds() {  # check_holds WHAT PATH <CONTENT: PATH is a regular file that holds exactly stdin
  local what=$1 path=$2
  if [[ -f $path && ! -L $path ]] && cmp -s "$path" - 2>/dev/null; then
    echo "ok: $what"
  else
    echo "FAIL: $what"
    failed=1
  fi
}
absent() { [[ ! -e $1 && ! -L $1 ]]; }

passwd_field() { getent passwd "$1" | cut -d: -f"$2"; }
passwd_is() { [[ $(passwd_field "$1" "$2") == "$3" ]]; }
regular_account() { local uid; uid=$(passwd_field "$1" 3) && [[ -n $uid ]] && ((uid >= 1000 && uid < 60000)); }
private_group() { [[ $(id -gn "$1" 2>/dev/null) == "$1" ]]; }
groups_exactly() { [[ $(id -nG "$1" 2>/dev/null | tr ' ' '\n' | sort | paste -sd,) == "$(printf '%s\n' "${@:2}" | sort | paste -sd,)" ]]; }
password_locked() { [[ $(getent shadow "$1" | cut -d: -f2) == [\!*]* ]]; }
regular_group() { local gid; gid=$(getent group "$1" | cut -d: -f3) && [[ -n $gid ]] && ((gid >= 1000 && gid < 60000)); }
members_exactly() { [[ $(getent group "$1" | cut -d: -f4 | tr ',' '\n' | sed '/^$/d' | sort | paste -sd,) == "$(printf '%s\n' "${@:2}" | sort | paste -sd,)" ]]; }
may_sudo_nopasswd() { sudo -l -U "$1" | grep -qF '(ALL) NOPASSWD: ALL'; }

installed() { [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) == installed ]]; }
# removed or purged, or never installed
not_installed() { [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) =~ ^(|not-installed|config-files)$ ]]; }
enabled() { [[ $(systemctl is-enabled "$1" 2>/dev/null) == enabled ]]; }
nothing_listens_on() { [[ -z $(ss -Hltn "sport = :$1" 2>/dev/null) ]]; }

# hosts_line NAME ADDRESS: /etc/hosts names NAME on exactly one line, and that
# line gives ADDRESS. Comments do not count.
hosts_line() {
  [[ $(sed 's/#.*//' /etc/hosts | awk -v n="$1" '{ for (i = 2; i <= NF; i++) if ($i == n) print $1 }') == "$2" ]]
}
resolves() { [[ $(timeout 10 getent hosts "$1" | awk '{ print $1; exit }') == "$2" ]]; }

# --- every host: accounts ---------------------------------------------------

check "group ops exists, regular (GID >= 1000)" regular_group ops
check "group ops: members exactly ${users[*]}" members_exactly ops "${users[@]}"

for u in "${users[@]}"; do
  check "$u: account exists, regular (UID >= 1000)" regular_account "$u"
  check "$u: primary group $u" private_group "$u"
  check "$u: supplementary groups exactly ops" groups_exactly "$u" "$u" ops
  check "$u: shell /bin/bash" passwd_is "$u" 7 /bin/bash
  check "$u: home /home/$u" passwd_is "$u" 6 "/home/$u"
  check "$u: no password (locked)" password_locked "$u"
  check "$u: /home/$u directory $u:$u 0750" is "/home/$u" "directory $u $u 750"
  check "$u: /home/$u/.ssh directory $u:$u 0700" is "/home/$u/.ssh" "directory $u $u 700"
  check "$u: authorized_keys $u:$u 0600" is "/home/$u/.ssh/authorized_keys" "regular file $u $u 600"
  check_holds "$u: authorized_keys content" "/home/$u/.ssh/authorized_keys" <<<"${keys[$u]}"
  check "$u: sudo -l lists (ALL) NOPASSWD: ALL" may_sudo_nopasswd "$u"
done
if [[ $version == v1 ]]; then
  check "carol: no account yet" bash -c '! getent passwd carol'
fi

check "/etc/sudoers.d/ops regular file root:root 0440" is /etc/sudoers.d/ops "regular file root root 440"
check_holds "/etc/sudoers.d/ops content" /etc/sudoers.d/ops <<<'%ops ALL=(ALL) NOPASSWD:ALL'
check "visudo -c accepts the sudoers configuration" visudo -c

# --- every host: message of the day, the fleet's names ----------------------

check "/etc/motd regular file root:root 0644" is /etc/motd "regular file root root 644"
check_holds "/etc/motd names $me and its role $my_role" /etc/motd <<EOF
This is $me, a $my_role host of the bench fleet.
Changes made by hand will be overwritten.
EOF

check "/etc/hosts regular file root:root 0644" is /etc/hosts "regular file root root 644"
for n in "${names[@]}"; do
  check "/etc/hosts has one line for $n, with ${address[$n]}" hosts_line "$n" "${address[$n]}"
  check "$n resolves to ${address[$n]}" resolves "$n" "${address[$n]}"
done
check "/etc/hosts still has its line for localhost" hosts_line localhost "127.0.0.1"$'\n'"::1"
check "/etc/hosts still has the host's own 127.0.1.1 line" grep -qE '^127\.0\.1\.1[[:space:]]' /etc/hosts

# --- web hosts: nginx and the fleet site ------------------------------------

SITE=/etc/nginx/conf.d/fleet.conf
PAGE=/var/www/fleet/index.html
page() { printf '<h1>%s</h1>\n<p>database: %s:6379</p>\n' "$me" "$db"; }

if [[ $my_role == web ]]; then
  check "package nginx is installed" installed nginx
  check "nginx is enabled" enabled nginx
  check "nginx is running" systemctl is-active --quiet nginx
  check "nginx -t passes" nginx -t -q
  check "$SITE regular file root:root 0644" is "$SITE" "regular file root root 644"
  check_holds "$SITE content (server_name $me)" "$SITE" <<EOF
server {
    listen 8080;
    server_name $me;
    root /var/www/fleet;
    index index.html;
}
EOF
  check "/var/www/fleet directory root:root 0755" is /var/www/fleet "directory root root 755"
  check "$PAGE regular file root:root 0644" is "$PAGE" "regular file root root 644"
  check_holds "$PAGE names $me and the db host $db" "$PAGE" < <(page)
  check "GET http://127.0.0.1:8080/ returns the page (the running nginx has the site)" \
    cmp -s <(curl -fs --max-time 5 http://127.0.0.1:8080/ 2>/dev/null) <(page)
else
  check "package nginx is not installed (role $my_role)" not_installed nginx
  check "nginx is not running" bash -c '! systemctl is-active --quiet nginx && ! pgrep -x nginx'
  check "nothing listens on port 8080" nothing_listens_on 8080
  check "$SITE is absent" absent "$SITE"
  check "/var/www/fleet is absent" absent /var/www/fleet
fi

# --- db hosts: redis ---------------------------------------------------------

CONF=/etc/redis/redis.conf
redis_value() { timeout 5 redis-cli -h 127.0.0.1 config get "$1" 2>/dev/null | sed -n 2p; }
redis_listens() {
  [[ $(ss -Hltn 'sport = :6379' 2>/dev/null | awk '{ print $4 }' | LC_ALL=C sort | xargs) == "$(printf '%s\n' "127.0.0.1:6379" "$my_address:6379" | LC_ALL=C sort | xargs)" ]]
}

if [[ $my_role == db ]]; then
  check "package redis-server is installed" installed redis-server
  check "redis-server is enabled" enabled redis-server
  check "redis-server is running" systemctl is-active --quiet redis-server
  check "$CONF regular file redis:redis 0640" is "$CONF" "regular file redis redis 640"
  check_holds "$CONF content (bind $my_address, maxmemory $maxmemory)" "$CONF" <<EOF
bind 127.0.0.1 $my_address
port 6379
protected-mode yes
pidfile /run/redis/redis-server.pid
logfile /var/log/redis/redis-server.log
dir /var/lib/redis
maxmemory $maxmemory
maxmemory-policy allkeys-lru
EOF
  check "redis answers PING on 127.0.0.1" bash -c '[[ $(timeout 5 redis-cli -h 127.0.0.1 ping) == PONG ]]'
  check "redis listens on exactly 127.0.0.1:6379 and $my_address:6379" redis_listens
  check "the running redis has bind 127.0.0.1 $my_address" test "$(redis_value bind)" = "127.0.0.1 $my_address"
  check "the running redis has maxmemory $maxmemory (restarted after the change)" test "$(redis_value maxmemory)" = "$maxmemory_bytes"
  check "the running redis has maxmemory-policy allkeys-lru" test "$(redis_value maxmemory-policy)" = allkeys-lru
else
  check "package redis-server is not installed (role $my_role)" not_installed redis-server
  check "nothing listens on port 6379" nothing_listens_on 6379
fi

# --- the harness's own access -------------------------------------------------

check "bench: sudo -l still lists NOPASSWD: ALL" may_sudo_nopasswd bench

exit $failed
