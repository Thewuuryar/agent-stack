#!/bin/sh
set -eu
k=/etc/ssh/hostkeys/ssh_host_ed25519_key
[ -f "$k" ] || ssh-keygen -q -t ed25519 -N '' -f "$k"
dockerd >/var/log/dockerd.log 2>&1 &
exec /usr/sbin/sshd -D -e
