#!/usr/bin/env bash
# verify.sh v1|v2: checks the nginx-site end state (spec.md). Runs as root on
# the target, changes nothing, prints one ok:/FAIL: line per check.
set -u

case ${1:-} in
  v1) port=80;   name=bench.example.com; files="index.html robots.txt" ;;
  v2) port=8080; name=app.example.com;   files="health index.html" ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac
v=$1

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
check() { # check WHAT COMMAND...: ok when the command succeeds
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$what"; else fail "$what"; fi
}

vhost_content() {
  cat <<EOF
server {
    listen $port;
    listen [::]:$port;
    server_name $name;

    root /var/www/bench;
    index index.html;

    gzip on;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
}

index_content() {
  cat <<EOF
<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <title>bench</title>
  </head>
  <body>
    <h1>Hello from bench $v</h1>
  </body>
</html>
EOF
}

robots_content() {
  printf 'User-agent: *\nDisallow: /\n'
}

health_content() {
  printf 'ok\n'
}

# file_is PATH MODE CONTENT_FUNCTION: a regular file, root:root, exact content
file_is() {
  local path=$1 mode=$2 content=$3 meta diff
  meta=$(stat -c '%F %a %U:%G' "$path" 2>/dev/null)
  if [ "$meta" = "regular file $mode root:root" ]; then
    ok "$path is a regular file, root:root, mode 0$mode"
  else
    fail "$path is a regular file, root:root, mode 0$mode (found: ${meta:-missing})"
  fi
  if diff=$(cmp "$path" <($content) 2>&1); then
    ok "$path has the expected content"
  else
    fail "$path has the expected content (${diff##*: })"
  fi
}

links_to() { [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
md5_is() { [ -n "$2" ] && [ -f "$1" ] && [ ! -L "$1" ] && [ "$(md5sum <"$1" | cut -d' ' -f1)" = "$2" ]; }

# start time of a process, in fractional seconds since the epoch
proc_start() {
  local ticks
  ticks=$(sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | awk '{print $20}') || return 1
  [ -n "$ticks" ] || return 1
  awk -v t="$ticks" -v hz="$(getconf CLK_TCK)" -v now="$(date +%s.%N)" \
    '{printf "%.3f\n", now - ($1 - t / hz)}' /proc/uptime
}

# --- package and service ---------------------------------------------------

check "package nginx is installed" \
  test "$(dpkg-query -W -f='${Status}' nginx 2>/dev/null)" = "install ok installed"
check "nginx is enabled" test "$(systemctl is-enabled nginx 2>/dev/null)" = enabled
check "nginx is running" systemctl is-active --quiet nginx
check "nginx -t passes" nginx -t -q

# --- files -----------------------------------------------------------------

file_is /etc/nginx/sites-available/bench 644 vhost_content

check "/etc/nginx/sites-enabled/bench is a symlink to /etc/nginx/sites-available/bench" \
  links_to /etc/nginx/sites-enabled/bench /etc/nginx/sites-available/bench
check "/etc/nginx/sites-enabled/default is absent" absent /etc/nginx/sites-enabled/default
check "/etc/nginx/sites-enabled holds exactly: bench" \
  test "$(ls -A /etc/nginx/sites-enabled 2>/dev/null | LC_ALL=C sort | xargs)" = bench

# the package's default site is left as installed: its md5 is the one dpkg recorded
default_md5=$(dpkg-query -W -f='${Conffiles}\n' 2>/dev/null |
  awk '$1 == "/etc/nginx/sites-available/default" {print $2; exit}')
check "/etc/nginx/sites-available/default is left as the package installed it" \
  md5_is /etc/nginx/sites-available/default "$default_md5"

meta=$(stat -c '%F %a %U:%G' /var/www/bench 2>/dev/null)
check "/var/www/bench is a directory, root:root, mode 0755" test "$meta" = "directory 755 root:root"
check "/var/www/bench holds exactly: $files" \
  test "$(ls -A /var/www/bench 2>/dev/null | LC_ALL=C sort | xargs)" = "$files"
file_is /var/www/bench/index.html 644 index_content
if [ "$v" = v1 ]; then
  file_is /var/www/bench/robots.txt 644 robots_content
else
  file_is /var/www/bench/health 644 health_content
  check "/var/www/bench/robots.txt is removed" absent /var/www/bench/robots.txt
fi

# --- the running configuration ---------------------------------------------

# after a reload, old workers finish gracefully: give them a moment
for _ in $(seq 20); do
  pgrep -f '^nginx: worker process is shutting down' >/dev/null || break
  sleep 0.25
done

master=$(systemctl show -p MainPID --value nginx 2>/dev/null)
mtime=$(stat -c '%.9Y' /etc/nginx/sites-available/bench 2>/dev/null)
workers=$( [ "${master:-0}" -gt 0 ] && pgrep -P "$master" )
current=0
if [ -n "$mtime" ] && [ -n "$workers" ]; then
  current=1
  for w in $workers; do
    s=$(proc_start "$w") || { current=0; break; }
    # 0.5 s of slack for the clock reads; a missed reload is older than that
    awk -v s="$s" -v m="$mtime" 'BEGIN {exit !(s + 0.5 >= m)}' || current=0
  done
fi
if [ "$current" = 1 ]; then
  ok "nginx workers started after the vhost was last written (running config is current)"
else
  fail "nginx workers started after the vhost was last written (running config is current)"
fi
if [ "$v" = v2 ]; then
  s=$( [ "${master:-0}" -gt 0 ] && proc_start "$master" )
  check "nginx was reloaded, not restarted (master started before the vhost was last written)" \
    awk -v s="${s:-}" -v m="${mtime:-}" 'BEGIN {exit !(s != "" && m != "" && s < m)}'
fi

listening=$(ss -Hltnp 2>/dev/null | awk '/"nginx"/ {print $4}' | LC_ALL=C sort -u | xargs)
check "nginx listens on exactly 0.0.0.0:$port [::]:$port" test "$listening" = "0.0.0.0:$port [::]:$port"
if [ "$v" = v2 ]; then
  check "nothing listens on port 80" test -z "$(ss -Hltn 'sport = :80' 2>/dev/null)"
fi

# --- HTTP ------------------------------------------------------------------

get() { # get URL [HOST]: the body of a 2xx response
  curl -fs --max-time 5 -H "Host: ${2:-$name}" "$1" 2>/dev/null
}
status() { # status URL: the response's status code
  curl -s --max-time 5 -o /dev/null -w '%{http_code}' -H "Host: $name" "$1"
}

check "GET http://127.0.0.1:$port/ (Host: $name) returns index.html" \
  cmp -s <(get "http://127.0.0.1:$port/") <(index_content)
check "GET http://127.0.0.1:$port/ with any other Host returns index.html (no default site)" \
  cmp -s <(get "http://127.0.0.1:$port/" other.invalid) <(index_content)
check "GET http://[::1]:$port/ returns index.html" \
  cmp -s <(get "http://[::1]:$port/") <(index_content)
check "GET / is gzipped on request" \
  grep -qi '^content-encoding: gzip' <(curl -s --max-time 5 -o /dev/null -D - \
    -H "Host: $name" -H 'Accept-Encoding: gzip' "http://127.0.0.1:$port/")
if [ "$v" = v1 ]; then
  check "GET /robots.txt returns robots.txt" \
    cmp -s <(get "http://127.0.0.1:$port/robots.txt") <(robots_content)
else
  check "GET /health returns ok" cmp -s <(get "http://127.0.0.1:$port/health") <(health_content)
  check "GET /robots.txt returns 404" test "$(status "http://127.0.0.1:$port/robots.txt")" = 404
fi

exit "$failed"
