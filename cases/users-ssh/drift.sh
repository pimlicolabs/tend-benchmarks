#!/usr/bin/env bash
# Hand edits after v1: a setting appended to the sshd drop-in, and ssh reloaded
# as a person would; alice's authorized_keys deleted.
set -euo pipefail

echo 'ClientAliveInterval 300' >>/etc/ssh/sshd_config.d/10-hardening.conf
systemctl reload ssh </dev/null

rm /home/alice/.ssh/authorized_keys
