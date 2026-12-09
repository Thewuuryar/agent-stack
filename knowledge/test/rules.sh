#!/bin/sh
# Network, label and image rules for knowledge/compose.yaml. Run from knowledge/.
set -eu

# Services that get a Muximux tile in examples/compose.muximux.yaml.
TILES="graphify-viewer codecharta openobserve sourcebot"
# Services allowed to publish a host port: web UIs only, on loopback.
UI_SERVICES="graphify-viewer codecharta openobserve sourcebot"

# Use .env when present, else the example values (required vars must be set).
env_file=.env
[ -f "$env_file" ] || env_file=.env.example

cfg=$(docker compose --env-file "$env_file" config --format json)
cfg_mux=$(docker compose --env-file "$env_file" -f compose.yaml -f examples/compose.muximux.yaml config --format json)

fail=

# Base render: every port on 127.0.0.1 and only UI services publish one, no
# muximux labels, no apps network; images pinned.
out=$(printf '%s' "$cfg" | jq -r --arg uis "$UI_SERVICES" '
  .services | to_entries[] | .key as $s | .value as $v
  | ($v.networks // {} | keys) as $nets
  | ($uis | split(" ")) as $ui
  | (
      (($v.ports // [])[] as $p
        | (select($p.host_ip != "127.0.0.1")
            | "\($s): port \($p.published) on host_ip \($p.host_ip // "(none)"), want 127.0.0.1"),
          (select($ui | index($s) | not)
            | "\($s): publishes port \($p.published), not a UI service")
      ),
      ($v.labels // {} | keys[] | select(startswith("muximux.")) | "\($s): has label \(.)"),
      (select($nets | index("apps")) | "\($s): is on network apps"),
      (select(($v.image // "") | test(":[^:/@]+$") | not) | "\($s): image \($v.image // "(none)") has no tag"),
      (select(($v.image // "") | test(":latest$")) | "\($s): image uses latest")
    )
')
[ -z "$out" ] || fail="$fail$out
"

# Sourcebot's datastores are reachable only from the default network, never the host.
for c in "$cfg" "$cfg_mux"; do
  out=$(printf '%s' "$c" | jq -r '
    ["postgres", "redis"][] as $s
    | select((.services[$s].ports // []) | length > 0)
    | "\($s): publishes a port, want none"
  ')
  [ -z "$out" ] || fail="$fail$out
"
done

# Anytype: default (cloud sync) and knowledge-agents, nothing else.
out=$(printf '%s' "$cfg" | jq -r '
  (.services.anytype.networks // {} | keys) as $nets
  | select($nets != ["default", "knowledge-agents"])
  | "anytype: networks [\($nets | join(","))], want [default,knowledge-agents]"
')
[ -z "$out" ] || fail="$fail$out
"

# Graphify MCP: knowledge-agents only, no host port.
out=$(printf '%s' "$cfg" | jq -r '
  .services."graphify-mcp" as $s
  | ($s.networks // {} | keys) as $nets
  | (
      (select($nets != ["knowledge-agents"])
        | "graphify-mcp: networks [\($nets | join(","))], want [knowledge-agents]"),
      (select((($s.ports // []) | length) > 0)
        | "graphify-mcp: publishes a port, want none")
    )
')
[ -z "$out" ] || fail="$fail$out
"

# code-review-graph MCP: knowledge-agents only, no host port.
out=$(printf '%s' "$cfg" | jq -r '
  .services."code-review-graph-mcp" as $s
  | ($s.networks // {} | keys) as $nets
  | (
      (select($nets != ["knowledge-agents"])
        | "code-review-graph-mcp: networks [\($nets | join(","))], want [knowledge-agents]"),
      (select((($s.ports // []) | length) > 0)
        | "code-review-graph-mcp: publishes a port, want none")
    )
')
[ -z "$out" ] || fail="$fail$out
"

# Muximux render: services with a muximux label = services on apps = TILES.
out=$(printf '%s' "$cfg_mux" | jq -r --arg tiles "$TILES" '
  def names(f): [.services | to_entries[] | select(f) | .key] | sort;
  ($tiles | split(" ") | sort) as $want
  | names(.value.labels // {} | keys | any(startswith("muximux."))) as $labeled
  | names(.value.networks // {} | keys | index("apps")) as $on_apps
  | (
      (select($labeled != $want) | "muximux labels on [\($labeled | join(","))], want [\($want | join(","))]"),
      (select($on_apps != $want) | "apps network on [\($on_apps | join(","))], want [\($want | join(","))]"),
      (select(.services.anytype != null and (.services.anytype.networks // {} | keys | index("apps")))
        | "anytype: is on network apps"),
      (select(.services.anytype != null and (.services.anytype.labels // {} | keys | any(startswith("muximux."))))
        | "anytype: has a muximux label"),
      (select(.services.openobserve.networks // {} | keys | index("knowledge-telemetry") | not)
        | "openobserve: lost knowledge-telemetry in the muximux render"),
      (select(.services.sourcebot.networks // {} | keys | index("default") | not)
        | "sourcebot: lost default in the muximux render")
    )
')
[ -z "$out" ] || fail="$fail$out
"

if [ -n "$fail" ]; then
  printf '%s' "$fail" >&2
  exit 1
fi
echo "knowledge rules ok"
