#!/bin/sh
# Brings up the web services and probes them over the apps network. Needs
# Docker; meant for CI. Run from knowledge/.
set -eu

# STACK_DATA and WORKSPACES_DIR come from .env.
set -a
# shellcheck disable=SC1091
. ./.env
set +a

compose() {
  docker compose -f compose.yaml -f examples/compose.muximux.yaml "$@"
}

docker network inspect apps >/dev/null 2>&1 || docker network create apps >/dev/null
for n in knowledge-agents knowledge-telemetry; do
  docker network inspect "$n" >/dev/null 2>&1 || docker network create --internal "$n" >/dev/null
done

mkdir -p "$STACK_DATA/openobserve" "$WORKSPACES_DIR/.knowledge-site"
echo hello >"$WORKSPACES_DIR/.knowledge-site/hello.txt"
chmod a+rx "$WORKSPACES_DIR" "$WORKSPACES_DIR/.knowledge-site"
chmod a+r "$WORKSPACES_DIR/.knowledge-site/hello.txt"

trap 'compose down' EXIT

compose up -d graphify-viewer codecharta openobserve

for url in http://graphify-viewer:8080/hello.txt http://codecharta:80/ http://openobserve:5080/healthz; do
  ok=
  i=0
  while [ "$i" -lt 30 ]; do
    if docker run --rm --network apps caddy:2.11.9-alpine wget -qO- "$url" >/dev/null 2>&1; then
      ok=1
      break
    fi
    i=$((i + 1))
    sleep 2
  done
  if [ -z "$ok" ]; then
    echo "smoke: $url did not answer" >&2
    compose logs >&2
    exit 1
  fi
  echo "smoke: $url ok"
done
echo "knowledge smoke ok"
