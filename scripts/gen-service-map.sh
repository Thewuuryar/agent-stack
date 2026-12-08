#!/bin/sh
# Regenerate the generated service map in docs/agent-stack.md and
# docs/knowledge-stack.md from the compose files.
#
# Needs only `docker compose` and `jq`. Output is sorted, so two runs are
# byte-identical and CI can guard it with `git diff --exit-code docs/`.
#
# The agent stack is rendered with `--profile automation`: without it Compose
# drops the profile-gated `dagu` service and the generated map would miss a
# service that the hand-drawn overview and the Services table document.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/gen-service-map.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT
filter="$tmpdir/filter.jq"
body="$tmpdir/body"
block="$tmpdir/block"

# One node per service, network and published port, then the edges.
# `keys` and `unique` sort, so the output is stable.
cat > "$filter" <<'JQ'
. as $c
| [ "flowchart LR"
  , ( $c.services
      | keys[] as $s
      | "  svc_\($s)[\"\($s)<br/>\($c.services[$s].image)\"]" )
  , ( $c.networks
      | keys[] as $n
      | "  net_\($n)[\"\($n)\(if $c.networks[$n].internal == true then " (internal)" else "" end)\"]" )
  , ( [ ($c.services[].ports // []) | .[].published ]
      | unique[]
      | "  port_\(.)[\"127.0.0.1:\(.)\"]" )
  , ( $c.services
      | keys[] as $s
      | ( ($c.services[$s].networks // {}) | keys[] as $n
          | "  svc_\($s) --> net_\($n)" ) )
  , ( $c.services
      | keys[] as $s
      | ( [ ($c.services[$s].ports // []) | .[].published ]
          | unique[] as $p
          | "  svc_\($s) --> port_\($p)" ) )
  ]
| .[]
JQ

render() {
  stack=$1
  doc=$2

  set -- --project-directory "$repo/$stack" \
         -f "$repo/$stack/compose.yaml" \
         --env-file "$repo/$stack/.env.example"
  if [ "$stack" = agent ]; then
    set -- "$@" --profile automation
  fi
  set -- "$@" config --format json

  # An empty environment keeps host variables such as OPENCHAMBER_PORT from
  # leaking into the render, so the committed output matches CI and any host.
  env -i PATH="$PATH" docker compose "$@" | jq -r -f "$filter" > "$body"

  if ! grep -q '<!-- generated:services -->' "$doc"; then
    echo "gen-service-map: missing generated markers in $doc" >&2
    exit 1
  fi

  { printf '```mermaid\n'; cat "$body"; printf '```\n'; } > "$block"

  # Replace whatever sits between the markers (the markers themselves stay).
  awk -v block="$block" '
    /<!-- generated:services -->/ {
      print
      while ((getline line < block) > 0) print line
      close(block)
      skip = 1
      next
    }
    /<!-- \/generated:services -->/ { skip = 0 }
    !skip { print }
  ' "$doc" > "$doc.new"

  mv "$doc.new" "$doc"
}

render agent docs/agent-stack.md
render knowledge docs/knowledge-stack.md
