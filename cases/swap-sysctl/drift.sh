#!/usr/bin/env bash
# Hand edits on a host in the v1 state (see spec.md), both to live state only:
# vm.swappiness set back to the image default in the running kernel, and the
# swap turned off. No file on disk changes.
set -eu
sysctl -w vm.swappiness=60
swapoff /swapfile
