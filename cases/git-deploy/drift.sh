#!/usr/bin/env bash
# Hand edits after v1 of case git-deploy: the service stopped and REVISION
# deleted. Each makes verify.sh v1 fail.
set -eu
systemctl stop spoon
rm /srv/app/REVISION
