#!/usr/bin/env bash
# The fleet-roles state on one host of the fleet, in plain bash:
#   reference.sh v1|v2 NAME NAME:ADDRESS:ROLE...
# with the arguments verify.sh gets. Proves the spec is achievable and that
# verify.sh accepts it; not benchmarked. Runs as root; v2 runs on a host in
# the v1 state.
set -euo pipefail
usage() { echo "usage: reference.sh v1|v2 NAME NAME:ADDRESS:ROLE..." >&2; exit 2; }

version=${1:-}
me=${2:-}
(($# >= 3)) || usage
shift 2

DEPLOY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMsxtAoC4lmDrEihVi5VHbmnw4/DgidO41LX4Sqth9xP deploy@workstation'
CAROL='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE9ZxiKDhJCUzV06uI4O7ate6kPKFgeWjbp+vLO0TvXZ carol@workstation'

declare -A keys
case $version in
  v1) users=(deploy); keys=([deploy]="$DEPLOY"); maxmemory=64mb ;;
  v2) users=(deploy carol); keys=([deploy]="$DEPLOY" [carol]="$CAROL"); maxmemory=128mb ;;
  *) usage ;;
esac

declare -A address role
names=()
db=
for h in "$@"; do
  IFS=: read -r n a r <<<"$h"
  names+=("$n")
  address[$n]=$a
  role[$n]=$r
  [[ $r == db ]] && db=$a
done
[[ -n ${role[$me]:-} && -n $db ]] || usage
my_address=${address[$me]}
my_role=${role[$me]}

export DEBIAN_FRONTEND=noninteractive

# put PATH MODE OWNER GROUP [VALIDATOR...]: make PATH hold stdin's content.
# VALIDATOR, run with the candidate file's path appended, must accept the new
# content before it replaces PATH. Sets changed=1 when the content changed.
put() {
  local path=$1 mode=$2 owner=$3 group=$4 tmp
  shift 4
  tmp=$(mktemp)
  cat >"$tmp"
  if [[ -f $path && ! -L $path ]] && cmp -s "$tmp" "$path"; then
    changed=0
    rm -f "$tmp"
    chown "$owner:$group" "$path"
    chmod "$mode" "$path"
    return
  fi
  changed=1
  if (($#)) && ! "$@" "$tmp" </dev/null >/dev/null; then
    rm -f "$tmp"
    echo "invalid content for $path" >&2
    exit 1
  fi
  chown "$owner:$group" "$tmp"
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$path"
}

apt_install() {
  if [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) != installed ]]; then
    apt-get install -y -q -o DPkg::Lock::Timeout=300 "$1" </dev/null
  fi
}

# --- every host ---------------------------------------------------------------

getent group ops >/dev/null || groupadd ops

for u in "${users[@]}"; do
  getent passwd "$u" >/dev/null || useradd --create-home --shell /bin/bash "$u"
  usermod --shell /bin/bash --home "/home/$u" --groups ops "$u"
  install -d -m 0750 -o "$u" -g "$u" "/home/$u"
  install -d -m 0700 -o "$u" -g "$u" "/home/$u/.ssh"
  put "/home/$u/.ssh/authorized_keys" 0600 "$u" "$u" <<<"${keys[$u]}"
done

put /etc/sudoers.d/ops 0440 root root visudo -cf <<'EOF'
%ops ALL=(ALL) NOPASSWD:ALL
EOF

put /etc/motd 0644 root root <<EOF
This is $me, a $my_role host of the bench fleet.
Changes made by hand will be overwritten.
EOF

# one line per host of the fleet, at the end of /etc/hosts
for n in "${names[@]}"; do
  line="${address[$n]} $n"
  if ! grep -qxF "$line" /etc/hosts; then
    sed -i -E "/[[:space:]]$n([[:space:]]|\$)/d" /etc/hosts
    echo "$line" >>/etc/hosts
  fi
done

# --- web ------------------------------------------------------------------------

if [[ $my_role == web ]]; then
  apt_install nginx
  install -d -m 0755 -o root -g root /var/www/fleet
  put /var/www/fleet/index.html 0644 root root <<EOF
<h1>$me</h1>
<p>database: $db:6379</p>
EOF
  put /etc/nginx/conf.d/fleet.conf 0644 root root <<EOF
server {
    listen 8080;
    server_name $me;
    root /var/www/fleet;
    index index.html;
}
EOF
  systemctl enable --quiet nginx </dev/null
  if ! systemctl is-active --quiet nginx; then
    nginx -t
    systemctl start nginx </dev/null
  elif ((changed)); then
    nginx -t
    systemctl reload nginx </dev/null
  fi
else
  rm -f /etc/nginx/conf.d/fleet.conf
  rm -rf /var/www/fleet
  if [[ $(dpkg-query -W -f='${db:Status-Status}' nginx 2>/dev/null) == installed ]]; then
    apt-get remove -y -q -o DPkg::Lock::Timeout=300 nginx </dev/null
  fi
fi

# --- db -------------------------------------------------------------------------

if [[ $my_role == db ]]; then
  apt_install redis-server
  put /etc/redis/redis.conf 0640 redis redis <<EOF
bind 127.0.0.1 $my_address
port 6379
protected-mode yes
pidfile /run/redis/redis-server.pid
logfile /var/log/redis/redis-server.log
dir /var/lib/redis
maxmemory $maxmemory
maxmemory-policy allkeys-lru
EOF
  systemctl enable --quiet redis-server </dev/null
  if ! systemctl is-active --quiet redis-server; then
    systemctl start redis-server </dev/null
  elif ((changed)); then
    systemctl restart redis-server </dev/null
  fi
fi
