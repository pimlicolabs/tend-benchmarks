#!/usr/bin/env bash
# drift.sh: the hand edits for docker-compose, on a host in the v1 state.
# Takes the project down: its container and network are removed; the compose
# file and the image stay.
set -eu

cd /opt/whoami
docker compose down
echo "drift: docker compose down in /opt/whoami"
