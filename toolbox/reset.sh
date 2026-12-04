#!/bin/sh
# Host-side. Run from anywhere; usage: reset.sh [--deep]
# STACK_REPO_DIR: directory containing compose.yaml (defaults to the parent of
# the folder holding this script).
set -eu
cd "${STACK_REPO_DIR:-$(dirname "$0")/..}"
if docker compose exec -T toolbox pgrep -f 'openchamber@' >/dev/null 2>&1; then
  echo "ssh session open, skipping"; exit 0
fi
proj=$(docker compose config | sed -n 's/^name: //p')
if [ -n "$(docker compose ps -q toolbox)" ]; then
  docker compose exec -T toolbox sh -c '
    c=$(docker ps -aq); [ -z "$c" ] || docker rm -f $c
    docker system prune -af --volumes
    docker network prune -f'
fi
if [ "${1:-}" = "--deep" ]; then
  docker compose build --pull --no-cache toolbox
  docker compose rm -sf toolbox
  docker volume rm "${proj}_toolbox-home" "${proj}_toolbox-docker"
fi
docker compose up -d --no-deps --force-recreate toolbox
