#!/usr/bin/env bash
# Hand edits after v1 of case app-instances: alpha's service stopped, and
# gamma's page overwritten. Each makes verify.sh v1 fail.
set -eu
systemctl stop instance-alpha.service
echo 'edited by hand' >/srv/gamma/index.html
