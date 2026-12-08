#!/bin/sh
# Brings up the web services and probes them: the UIs on their host loopback
# ports, the Sourcebot gate over the apps network. Needs Docker; meant for CI.
# Run from knowledge/.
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
sudo mkdir -p "$STACK_DATA/sourcebot" "$STACK_DATA/sourcebot-postgres" "$STACK_DATA/sourcebot-redis"
sb_uid=$(docker run --rm --entrypoint id ghcr.io/sourcebot-dev/sourcebot:v6.1.4 -u sourcebot)
echo "sourcebot uid: $sb_uid"
sudo chown "$sb_uid" "$STACK_DATA/sourcebot"
sudo chown 70 "$STACK_DATA/sourcebot-postgres"
sudo chown 999 "$STACK_DATA/sourcebot-redis"
echo hello >"$WORKSPACES_DIR/.knowledge-site/hello.txt"
chmod a+rx "$WORKSPACES_DIR" "$WORKSPACES_DIR/.knowledge-site"
chmod a+r "$WORKSPACES_DIR/.knowledge-site/hello.txt"

trap 'compose down' EXIT

compose up -d graphify-viewer codecharta openobserve sourcebot sourcebot-gate postgres redis

# UIs answer on 127.0.0.1:<published port> from the host.
site_port=${KNOWLEDGE_SITE_PORT:-8380}
charta_port=${CODECHARTA_PORT:-8381}
observe_port=${OPENOBSERVE_PORT:-8382}

for url in \
  "http://127.0.0.1:$site_port/hello.txt" \
  "http://127.0.0.1:$charta_port/" \
  "http://127.0.0.1:$observe_port/healthz"; do
  if ! curl -fsS --retry 30 --retry-delay 2 --retry-all-errors "$url" >/dev/null 2>&1; then
    echo "smoke: $url did not answer" >&2
    compose logs >&2
    exit 1
  fi
  echo "smoke: $url ok"
done

url=http://sourcebot-gate:8080/
ok=
i=0
while [ "$i" -lt 30 ]; do
  # Any HTTP status below 500 counts; wget exits non-zero on 4xx, so parse stderr.
  status=$(docker run --rm --network apps caddy:2.11.9-alpine wget -S --spider "$url" 2>&1 \
    | sed -n 's|^ *HTTP/[0-9.]* \([0-9][0-9]*\).*|\1|p' | tail -n 1) || status=
  if [ -n "$status" ] && [ "$status" -lt 500 ]; then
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

echo "knowledge smoke ok"
