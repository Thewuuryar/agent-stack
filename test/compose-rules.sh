#!/bin/sh
# Network and label rules for compose.yaml. Run from the repo root.
set -eu

# Use .env when present, else the example values (WORKSPACES_DIR is required).
env_file=.env
[ -f "$env_file" ] || env_file=.env.example

cfg=$(docker compose --env-file "$env_file" config --format json)

# In compose JSON, `networks` is an object keyed by network name; a service
# without explicit networks appears under `default`.
fail=$(printf '%s' "$cfg" | jq -r '
  .services | to_entries[] | .key as $s | .value as $v
  | ($v.networks // {} | keys) as $nets
  | (
      ($v.labels // {} | keys[] | select(startswith("muximux.")) | "\($s): has label \(.)"),
      (select($nets | index("apps")) | "\($s): is on network apps"),
      (select(($s == "litellm" or $s == "cli-proxy-api") and ($nets | index("docker-api"))) | "\($s): is on network docker-api"),
      (select($s == "docker" and ($nets | index("default"))) | "\($s): is on network default")
    )
')

if [ -n "$fail" ]; then
  printf '%s\n' "$fail" >&2
  exit 1
fi
echo "compose rules ok"
