#!/bin/bash
# drift.sh: delete the backup-etc job by hand, wherever it lives (spec.md, Drift).
# Its line and the comment lines directly above it go; a /etc/cron.d file left
# without a job is deleted.
set -eu

job='^[[:space:]]*[0-9*@].*backup-etc'

drop_job() {
  awk '
    /^[ \t]*#/ { held = held $0 "\n"; next }
    /^[ \t]*[0-9*@].*backup-etc/ { held = ""; next }
    { printf "%s", held; held = ""; print }
    END { printf "%s", held }'
}

found=0
if crontab -l -u root 2>/dev/null | grep -qE "$job"; then
  crontab -l -u root | drop_job | crontab -u root -
  echo "removed backup-etc from root's crontab"
  found=1
fi
for f in /etc/cron.d/*; do
  [ -f "$f" ] && grep -qE "$job" "$f" || continue
  rest=$(drop_job < "$f")
  if grep -qE '^[[:space:]]*[0-9*@]' <<<"$rest"; then
    printf '%s\n' "$rest" > "$f"
    echo "removed backup-etc from $f"
  else
    rm -f "$f"
    echo "deleted $f"
  fi
  found=1
done

if [ "$found" = 0 ]; then
  echo "drift: no backup-etc job found" >&2
  exit 1
fi
