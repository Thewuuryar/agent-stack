#!/bin/sh
# Guard the hand-drawn overview diagrams in docs/agent-stack.md and
# docs/knowledge-stack.md.
#
# The overviews use Mermaid node ids of the form `svc_<service>` and
# `net_<network>`. A renamed or removed service silently leaves a dangling
# node there, so every such id must exist in the compose render. The generated
# blocks are guarded separately by `git diff --exit-code docs/` in CI; this
# script only covers what is written by hand.
#
# Needs only `docker compose`, `jq` and the usual POSIX tools.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)

status=0

fail() {
  echo "$1" >&2
  status=1
}

# Same render command as gen-service-map.sh (including `--profile automation`
# for the agent stack and the empty environment), so the two cannot drift.
render() {
  stack=$1

  set -- --project-directory "$repo/$stack" \
         -f "$repo/$stack/compose.yaml" \
         --env-file "$repo/$stack/.env.example"
  if [ "$stack" = agent ]; then
    set -- "$@" --profile automation
  fi
  set -- "$@" config --format json

  env -i PATH="$PATH" docker compose "$@"
}

check() {
  stack=$1
  doc="$repo/docs/$stack-stack.md"

  if ! grep -q '<!-- diagram:overview -->' "$doc"; then
    fail "$doc: missing diagram:overview marker"
    return
  fi

  config=$(render "$stack")
  services=$(printf '%s\n' "$config" | jq -r '.services | keys[]')
  networks=$(printf '%s\n' "$config" | jq -r '.networks | keys[]')
  block=$(sed -n '/<!-- diagram:overview -->/,/<!-- \/diagram:overview -->/p' "$doc")

  # Only svc_* and net_* ids are checked; port_* and bare ids are free form.
  for id in $(printf '%s\n' "$block" | grep -oE 'svc_[A-Za-z0-9_-]+' | sort -u); do
    printf '%s\n' "$services" | grep -qx "${id#svc_}" ||
      fail "$doc: unknown service id $id"
  done
  for id in $(printf '%s\n' "$block" | grep -oE 'net_[A-Za-z0-9_-]+' | sort -u); do
    printf '%s\n' "$networks" | grep -qx "${id#net_}" ||
      fail "$doc: unknown network id $id"
  done
}

check agent
check knowledge

if [ "$status" -ne 0 ]; then
  exit 1
fi

echo "check-diagram-names: ok"
