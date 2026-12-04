#!/bin/bash
# Tests for tb-run on temp dirs. Run: bash toolbox/test-tb-run.sh
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

export TB_RUN_ROOTS=$tmp/ws
# shellcheck disable=SC1091
. "$here/tb-run"

fails=0
check() { # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1 (expected '$2', got '$3')"; fails=$((fails + 1)); fi
}

mkdir -p "$tmp/ws/dirrepo/.git" "$tmp/ws/filerepo" "$tmp/ws/dirrepo/a/b" "$tmp/ws/none/x"
echo "gitdir: /elsewhere" > "$tmp/ws/filerepo/.git"

check ".git directory found" "$tmp/ws/dirrepo/.git" "$(tb_find_git "$tmp/ws/dirrepo")"
check ".git file found" "$tmp/ws/filerepo/.git" "$(tb_find_git "$tmp/ws/filerepo")"
check "nested cwd finds repo .git" "$tmp/ws/dirrepo/.git" "$(tb_find_git "$tmp/ws/dirrepo/a/b")"
check "no .git gives empty" "" "$(tb_find_git "$tmp/ws/none/x")"

# Refusal: writable .git, short wait.
out=$(TB_RUN_WAIT=1 TB_RUN_INTERVAL=1 bash "$here/tb-run" "$tmp/ws/dirrepo/a" -- echo ran 2>&1)
rc=$?
check "writable .git exits 77" 77 "$rc"
check "writable .git message" "tb: $tmp/ws/dirrepo/.git is writable; refusing to run (read-only .git protection not active, see /var/log/tb-protect-git.log)" "$out"

# Missing cwd.
bash "$here/tb-run" "$tmp/nope" -- echo ran >/dev/null 2>&1
check "missing cwd fails" 1 "$?"

# No .git: runs command.
out=$(bash "$here/tb-run" "$tmp/ws/none/x" -- echo ran 2>&1)
check "no .git runs command" ran "$out"

# Non-writable .git proceeds (not testable via chmod as root).
if [ "$(id -u)" = 0 ]; then
  echo "SKIP: non-writable .git proceeds (running as root; chmod cannot make it unwritable)"
else
  mkdir -p "$tmp/ws/ro/.git"
  chmod a-w "$tmp/ws/ro/.git"
  out=$(TB_RUN_WAIT=1 TB_RUN_INTERVAL=1 bash "$here/tb-run" "$tmp/ws/ro" -- echo ran 2>&1)
  check "non-writable .git proceeds to exec" ran "$out"
fi

[ "$fails" -eq 0 ] || { echo "$fails case(s) failed"; exit 1; }
echo "all passed"
