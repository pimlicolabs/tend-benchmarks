#!/usr/bin/env bash
# Hand edits after v1 of case binary-service: the service stopped and the
# binary's mode changed to 0700. Each makes verify.sh v1 fail.
set -eu
systemctl stop node_exporter
chmod 0700 /usr/local/bin/node_exporter
