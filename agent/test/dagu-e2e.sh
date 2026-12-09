#!/bin/sh
# End-to-end test for dagu/knowledge-site.yaml. CI only: it hands the runner's Docker socket to Dagu.
# Needs RUNNER_TEMP (set by GitHub Actions) and a local Docker daemon.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
ws="${RUNNER_TEMP:?set RUNNER_TEMP}/ws"

rm -rf "$ws"
cp -R "$here/fixtures/ws" "$ws"
mkdir "$ws/.knowledge-site"
# Job containers run as different users (root, ubuntu); all of them write here.
chmod 777 "$ws/.knowledge-site"
# `code-review-graph build` writes a `.code-review-graph` marker into the repo
# root unless the repo already has a `.git`/`.svn`/`.code-review-graph` marker,
# and it does so before it honors CRG_DATA_DIR. The workspace is mounted
# read-only, so give each fixture a `.git` marker here instead of committing it
# (git refuses to track a nested `.git` directory). An empty dir is enough:
# graphify treats an incomplete `.git` dir as "no VCS", so its scan is unaffected.
mkdir -p "$ws/sample/.git" "$ws/sample2/.git"

# Root plus tini, as the Dagu docs do for container steps, so the socket works whatever group owns it.
# $ws is mounted at the same path so the daemon resolves the DAG's bind sources on the runner.
docker run --rm \
	-v /var/run/docker.sock:/var/run/docker.sock \
	-e DOCKER_HOST=unix:///var/run/docker.sock \
	-e WORKSPACES_DIR="$ws" \
	-v "$ws:$ws" \
	-v "$here/../dagu:/dags:ro" \
	--user 0:0 \
	--entrypoint /usr/local/bin/tini \
	ghcr.io/dagucloud/dagu:2.28.1 \
	-g -- dagu start /dags/knowledge-site.yaml -- REPOS="sample sample2" MAPS=sample/README.md

for f in graphify/sample/graph.html graphify/sample/callflow.html graphify/_all/graph.json crg/sample/graph.html markmap/sample-README.md.html codecharta/sample.cc.json index.html; do
	test -s "$ws/.knowledge-site/$f" || {
		echo "FAIL: missing or empty $f" >&2
		exit 1
	}
done
echo ok
