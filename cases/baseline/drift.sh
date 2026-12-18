#!/usr/bin/env bash
# Hand edits on a host in the v1 state (see spec.md): the timezone changed with
# timedatectl (on Ubuntu 24.04 that changes /etc/localtime only), and /etc/motd
# overwritten.
set -eu
timedatectl set-timezone America/New_York
printf 'Hand-edited message of the day\n' > /etc/motd
