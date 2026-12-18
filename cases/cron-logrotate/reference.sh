#!/bin/bash
# reference.sh v1|v2: produce the cron-logrotate state with plain commands.
# The jobs go in /etc/cron.d, one file each.
set -eu

case ${1:-} in
  v1) backup_schedule='30 2 * * *'; rotate=14 ;;
  v2) backup_schedule='15 3 * * *'; rotate=30 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

put() { # put <path> <owner:group> <mode>, content on stdin; replaces atomically
  local tmp
  tmp=$(mktemp "$1.XXXXXX")
  cat > "$tmp"
  chown "$2" "$tmp"
  chmod "$3" "$tmp"
  mv "$tmp" "$1"
}

put /usr/local/bin/backup-etc root:root 0755 <<'EOF'
#!/bin/bash
# Archive /etc into /var/backups/etc-<YYYY-MM-DD>.tar.gz and keep the newest 7.
set -euo pipefail

umask 077
tar -czf "/var/backups/etc-$(date +%F).tar.gz" -C / etc
printf '%s\n' /var/backups/etc-*.tar.gz | head -n -7 | xargs -r rm -f --
EOF

put /etc/cron.d/backup-etc root:root 0644 <<EOF
$backup_schedule root /usr/local/bin/backup-etc
EOF

if [ "$1" = v1 ]; then
  put /etc/cron.d/cleanup-tmp root:root 0644 <<'EOF'
0 * * * * root find /tmp -xdev -type f -mtime +7 -delete
EOF
else
  rm -f /etc/cron.d/cleanup-tmp
fi

mkdir -p /var/log/bench-app
chown www-data:adm /var/log/bench-app
chmod 0750 /var/log/bench-app

put /etc/logrotate.d/bench-app root:root 0644 <<EOF
/var/log/bench-app/*.log {
    daily
    rotate $rotate
    compress
    missingok
    notifempty
    create 0640 www-data adm
}
EOF
