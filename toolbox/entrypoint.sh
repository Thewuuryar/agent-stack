#!/bin/sh
set -eu
k=/etc/ssh/hostkeys/ssh_host_ed25519_key
[ -f "$k" ] || ssh-keygen -q -t ed25519 -N '' -f "$k"
dockerd >/var/log/dockerd.log 2>&1 &

# Keep every .git read-only inside this container's mount namespace, so a build
# script cannot plant hooks/config that later run in the OpenChamber container.
# OpenChamber's own mounts are unaffected. Read-only paths are skipped ([ -w ] is false).
protect_git() {
  { find /home/openchamber/workspaces -maxdepth 3 -name .git -prune -print
    [ -d /home/openchamber/.local/share/opencode/worktree ] &&
      find /home/openchamber/.local/share/opencode/worktree -maxdepth 4 -name .git -prune -print
    true
  } 2>/dev/null | while IFS= read -r p; do
    [ -w "$p" ] || continue
    { mount --bind "$p" "$p" && mount -o remount,bind,ro "$p"; } >>/var/log/tb-protect-git.log 2>&1 ||
      echo "tb-protect-git: failed to protect $p" >>/var/log/tb-protect-git.log
  done
}
(
  while :; do
    protect_git || true
    sleep 30
  done
) &

exec /usr/sbin/sshd -D -e
