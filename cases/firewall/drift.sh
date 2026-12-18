#!/usr/bin/env bash
# drift.sh: the hand edit made after v1 (spec.md, Drift). Runs as root.
set -euo pipefail

# Deletes the IPv4 and IPv6 entries, saved and live. ufw exits 0 even when
# there is no such rule, so check that it is gone.
ufw delete allow 443/tcp
status=$(ufw status)
if grep -q '^443/tcp' <<<"$status"; then
  echo "drift: a 443/tcp rule is still there" >&2
  exit 1
fi
