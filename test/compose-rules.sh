#!/bin/sh
# Network and label rules for compose.yaml. Run from the repo root.
set -eu

# Use .env when present, else the example values (WORKSPACES_DIR is required).
env_file=.env
[ -f "$env_file" ] || env_file=.env.example

# Default render, the automation profile (adds dagu), and the knowledge override.
cfg=$(docker compose --env-file "$env_file" config --format json)
cfg_auto=$(docker compose --env-file "$env_file" --profile automation config --format json)
cfg_know=$(docker compose --env-file "$env_file" -f compose.yaml -f examples/compose.knowledge.yaml config --format json)

# In compose JSON, `networks` is an object keyed by network name; a service
# without explicit networks appears under `default`.
fail=
for c in "$cfg" "$cfg_auto" "$cfg_know"; do
  out=$(printf '%s' "$c" | jq -r '
    .services | to_entries[] | .key as $s | .value as $v
    | ($v.networks // {} | keys) as $nets
    | (
        ($v.labels // {} | keys[] | select(startswith("muximux.")) | "\($s): has label \(.)"),
        (select($nets | index("apps")) | "\($s): is on network apps"),
        (select(($s == "litellm" or $s == "cli-proxy-api") and ($nets | index("docker-api"))) | "\($s): is on network docker-api"),
        (select($s == "docker" and ($nets | index("default"))) | "\($s): is on network default")
      )
  ')
  [ -z "$out" ] || fail="$fail$out
"
done

# dagu (profile automation) must be on docker-api only.
out=$(printf '%s' "$cfg_auto" | jq -r '
  (.services.dagu.networks // {} | keys) as $nets
  | select($nets != ["docker-api"])
  | "dagu: networks must be exactly docker-api, got \($nets | join(","))"
')
[ -z "$out" ] || fail="$fail$out
"

# With the knowledge override, openchamber and docker gain one network each.
out=$(printf '%s' "$cfg_know" | jq -r '
  (.services.openchamber.networks // {} | keys) as $o
  | (.services.docker.networks // {} | keys) as $d
  | (
      (select($o != ["default", "docker-api", "knowledge-agents"])
        | "openchamber: networks must be default,docker-api,knowledge-agents, got \($o | join(","))"),
      (select($d != ["docker-api", "knowledge-telemetry"])
        | "docker: networks must be docker-api,knowledge-telemetry, got \($d | join(","))")
    )
')
[ -z "$out" ] || fail="$fail$out
"

# The MCP example must be valid JSON.
jq empty examples/opencode.anytype-mcp.json

if [ -n "$fail" ]; then
  printf '%s' "$fail" >&2
  exit 1
fi
echo "compose rules ok"
