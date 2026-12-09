#!/bin/sh
# One `code-review-graph serve --http` per repo in CRG_REPOS (space-separated),
# repo i on port 5555+i, reading the graph the Dagu job built at /data/<repo>.
# The graphs are mounted read-only, hence CRG_READ_ONLY=1.
set -eu

pids=
i=0
# Deliberate word splitting: CRG_REPOS is a space-separated list.
# shellcheck disable=SC2086
for r in $CRG_REPOS; do
  (
    cd "/repos/$r" || exit 1
    CRG_DATA_DIR="/data/$r" \
    CRG_READ_ONLY=1 \
    exec code-review-graph serve --http --host 0.0.0.0 --port "$((5555 + i))"
  ) &
  pids="$pids $!"
  i=$((i + 1))
done

# shellcheck disable=SC2086 # $pids is a list of pids, split on purpose.
trap 'kill $pids 2>/dev/null || true' TERM INT

status=0
for pid in $pids; do
  wait "$pid" || status=1
done
exit "$status"
