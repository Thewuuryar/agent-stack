#!/bin/sh
# Integration test for bin/tb; needs a local Docker daemon.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
PATH="$here/../bin:$PATH"
export PATH
unset TB_IMAGE

tmp=$(mktemp -d "${TMPDIR:-/tmp}/tb-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

mkrepo() {
	mkdir "$1"
	git init -q "$1"
	chmod 777 "$1"
}

mkrepo "$tmp/repo"
echo alpine >"$tmp/repo/.tb"
cd "$tmp/repo"

tb true || fail "tb true should exit 0"

tb touch x || fail "tb touch x should succeed"
[ "$(stat -c %u x)" = 1000 ] || fail "x should be owned by uid 1000, got $(stat -c %u x)"

if tb touch .git/x 2>/dev/null; then
	fail "tb touch .git/x should fail (.git is read-only)"
fi

mkrepo "$tmp/bare"
cd "$tmp/bare"
rc=0
tb true 2>/dev/null || rc=$?
[ "$rc" = 2 ] || fail "tb without .tb should exit 2, got $rc"

echo "ok"
