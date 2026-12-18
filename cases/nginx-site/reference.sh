#!/usr/bin/env bash
# reference.sh v1|v2: plain bash that produces the nginx-site state (spec.md).
# Runs as root on the target; v2 runs on a host in the v1 state. It proves the
# spec is achievable and that verify.sh accepts it; it is not benchmarked.
set -euo pipefail

case ${1:-} in
  v1) port=80;   name=bench.example.com ;;
  v2) port=8080; name=app.example.com ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac
v=$1

# put PATH: write stdin to PATH (root:root 0644) unless it already holds
# exactly that; sets wrote=1 when it wrote the file
put() {
  local path=$1 tmp
  tmp=$(mktemp)
  cat >"$tmp"
  wrote=0
  if [ -f "$path" ] && [ ! -L "$path" ] && cmp -s "$tmp" "$path"; then
    chown root:root "$path"
    chmod 0644 "$path"
  else
    install -o root -g root -m 0644 "$tmp" "$path"
    wrote=1
  fi
  rm -f "$tmp"
}

if [ "$(dpkg-query -W -f='${Status}' nginx 2>/dev/null)" != "install ok installed" ]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q -o DPkg::Lock::Timeout=300 nginx
fi

install -d -o root -g root -m 0755 /var/www/bench
put /var/www/bench/index.html <<EOF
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
if [ "$v" = v1 ]; then
  put /var/www/bench/robots.txt < <(printf 'User-agent: *\nDisallow: /\n')
else
  put /var/www/bench/health < <(printf 'ok\n')
  rm -f /var/www/bench/robots.txt
fi

# a change to the vhost or to sites-enabled reloads nginx
put /etc/nginx/sites-available/bench <<EOF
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
changed=$wrote
if [ "$(readlink /etc/nginx/sites-enabled/bench || true)" != /etc/nginx/sites-available/bench ]; then
  ln -sfn /etc/nginx/sites-available/bench /etc/nginx/sites-enabled/bench
  changed=1
fi
if [ -e /etc/nginx/sites-enabled/default ] || [ -L /etc/nginx/sites-enabled/default ]; then
  rm /etc/nginx/sites-enabled/default
  changed=1
fi

systemctl enable --quiet nginx
if ! systemctl is-active --quiet nginx; then
  nginx -t
  systemctl start nginx
elif [ "$changed" = 1 ]; then
  nginx -t
  systemctl reload nginx
fi
