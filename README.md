# agent-stack

One Compose host that runs four services: `openchamber` (agent UI), `cli-proxy-api` (model provider, "cpa"), `litellm` (model gateway with provider fallback) and `docker` (Docker-in-Docker on Sysbox).
Builds run in throwaway containers through the `tb` script, not on the host.

## Layout

| Path | What |
|---|---|
| `/opt/agent-stack-test/agent` | agent compose and `.env` |
| `/opt/agent-stack-test/data` | persistent data (`STACK_DATA`) |
| `/opt/agent-stack-test/data/config` | config: openchamber, plans, cliproxyapi, litellm, `secrets.env` (`AGENT_CONFIG_DIR`) |
| `/opt/agent-stack-test/workspace` | project checkouts, mounted at the same path in openchamber and docker (`WORKSPACES_DIR`) |

`data/` and `workspace/` are git-ignored.

## Agent stack

Architecture: [docs/agent-stack.md](docs/agent-stack.md).

### Install on Ubuntu

Ubuntu 22.04 or 24.04, amd64 or arm64, run as a normal user with sudo. Run the blocks in order.

#### 1. Check the kernel

Sysbox and the uid 1000 mapping need idmapped mounts, kernel 5.12 or newer. Stock 22.04 and 24.04 kernels qualify.

```bash
uname -r
```

#### 2. Install Docker Engine and Compose

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git openssl jq wget
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker "$USER"
```

Log out and back in so the `docker` group applies, then check:

```bash
docker run --rm hello-world
docker compose version
```

Compose must be 2.24 or newer.

#### 3. Install Sysbox

The installer restarts Docker, so on a server that already runs containers, stop them first.

```bash
SYSBOX_VERSION=0.7.2
ARCH=$(dpkg --print-architecture)
case "$ARCH" in
  amd64) SYSBOX_SHA=50cde0e1124c2f028792ca66ab6b3949730ec38768dca1ef93d669802275ddd9 ;;
  arm64) SYSBOX_SHA=b565c1ae4fbd4df4892e771edf121e4308db5b4699402b45768d00cda52ea2e9 ;;
  *) echo "unsupported arch: $ARCH" >&2; false ;;
esac
DEB=sysbox-ce_${SYSBOX_VERSION}.linux_${ARCH}.deb
wget -O "/tmp/$DEB" "https://github.com/nestybox/sysbox/releases/download/v${SYSBOX_VERSION}/$DEB"
echo "$SYSBOX_SHA  /tmp/$DEB" | sha256sum -c -
docker ps -aq | xargs -r docker rm -f
sudo apt-get install -y "/tmp/$DEB"
rm "/tmp/$DEB"
systemctl is-active sysbox
docker info --format '{{json .Runtimes}}' | grep -o sysbox-runc
```

The last two lines must print `active` and `sysbox-runc`.

#### 4. Clone the repo

```bash
sudo mkdir -p /opt/agent-stack-test
sudo chown "$USER":"$USER" /opt/agent-stack-test
git clone https://github.com/Thewuuryar/agent-stack.git /opt/agent-stack-test
cd /opt/agent-stack-test/agent
```

All later blocks run from `/opt/agent-stack-test/agent`.

#### 5. Create .env

The paths in `.env.example` already point at the layout above. This block fills the four secrets with random values.

```bash
cp .env.example .env
chmod 600 .env
for key in OPENCHAMBER_UI_PASSWORD LITELLM_MASTER_KEY CPA_API_KEY DAGU_PASSWORD; do
  sed -i "s|^$key=.*|$key=$(openssl rand -hex 24)|" .env
done
grep -E '^(OPENCHAMBER_UI_PASSWORD|DAGU_PASSWORD)=' .env
```

The last line prints the UI passwords; keep them. Optional ports (`OPENCHAMBER_PORT`, `CPA_PORT`, `CPA_OAUTH_PORT`, `DAGU_PORT`) are commented in `.env`.

#### 6. Create the folders

Every bind mount uses `create_host_path: false`, so the folders must exist. openchamber and dagu run as uid 1000, so their folders and the workspace belong to that uid, or the container exits with `EACCES` and restarts in a loop.

```bash
set -a; . ./.env; set +a
mkdir -p "$STACK_DATA"/docker-certs/client \
         "$STACK_DATA"/docker \
         "$STACK_DATA"/openchamber/local/bin \
         "$STACK_DATA"/openchamber/cache \
         "$STACK_DATA"/openchamber/ssh \
         "$STACK_DATA"/dagu \
         "$AGENT_CONFIG_DIR"/openchamber \
         "$AGENT_CONFIG_DIR"/plans \
         "$AGENT_CONFIG_DIR"/cliproxyapi/auths \
         "$AGENT_CONFIG_DIR"/litellm \
         "$WORKSPACES_DIR"
sudo chown -R 1000:1000 "$AGENT_CONFIG_DIR"/openchamber \
         "$AGENT_CONFIG_DIR"/plans \
         "$STACK_DATA"/openchamber \
         "$STACK_DATA"/dagu \
         "$WORKSPACES_DIR"
sudo chmod 700 "$STACK_DATA"/openchamber/ssh
```

#### 7. Configure cli-proxy-api

A minimal config that accepts `CPA_API_KEY` (litellm sends it). Add provider logins and API keys afterwards, following the [CLIProxyAPI docs](https://github.com/router-for-me/CLIProxyAPI) and its `config.example.yaml`; OAuth logins are saved in `data/config/cliproxyapi/auths`.

```bash
cat > "$AGENT_CONFIG_DIR"/cliproxyapi/config.yaml <<EOF
config-version: 8
server:
  port: 8317
access:
  api-keys:
    - "$CPA_API_KEY"
EOF
chmod 600 "$AGENT_CONFIG_DIR"/cliproxyapi/config.yaml
```

#### 8. Configure litellm

Copy the example, then replace the placeholder model names, ids and base URL.

```bash
cp examples/litellm/config.yaml "$AGENT_CONFIG_DIR"/litellm/config.yaml
${EDITOR:-nano} "$AGENT_CONFIG_DIR"/litellm/config.yaml
```

#### 9. Provider keys (optional)

`openchamber` and `litellm` load `data/config/secrets.env` if it exists. Put provider keys there, one `NAME=value` per line, for example `COMMANDCODE_API_KEY`, which the example litellm config reads.

```bash
install -m 600 /dev/null "$AGENT_CONFIG_DIR"/secrets.env
${EDITOR:-nano} "$AGENT_CONFIG_DIR"/secrets.env
```

#### 10. Start

```bash
bin/preflight
docker compose pull
docker compose up -d
docker compose ps
```

`bin/preflight` must print `ok`. All four services should show `running`.

#### 11. Docker CLI and tb in openchamber

The openchamber image has no Docker CLI. This puts the static client and `tb` in `data/openchamber/local/bin`, which is `~/.local/bin` in the container, so they survive restarts.

```bash
DOCKER_CLI_VERSION=29.10.1
curl -fsSL "https://download.docker.com/linux/static/stable/$(uname -m)/docker-${DOCKER_CLI_VERSION}.tgz" | tar -xz -C /tmp docker/docker
sudo install -o 1000 -g 1000 -m 755 /tmp/docker/docker "$STACK_DATA"/openchamber/local/bin/docker
sudo install -o 1000 -g 1000 -m 755 bin/tb "$STACK_DATA"/openchamber/local/bin/tb
rm -rf /tmp/docker
```

#### 12. Check the deploy

```bash
docker compose exec openchamber sh -c 'export PATH="$HOME/.local/bin:$PATH"; docker version'
docker compose exec -w "$WORKSPACES_DIR" openchamber sh -c 'export PATH="$HOME/.local/bin:$PATH"; git init -q tb-check && cd tb-check && echo alpine > .tb && tb touch x && ls -n x'
sudo rm -rf "$WORKSPACES_DIR"/tb-check
git status --short
```

`docker version` shows a Server section (TLS to the nested daemon works). `ls -n x` shows uid 1000. `git status --short` prints nothing (data and workspace are ignored). Still a manual check: litellm switches to the cpa model when goat returns its quota error.

#### 13. Open the UI

Ports are bound to 127.0.0.1 only. From your own machine (replace `<user>@<server>`):

```bash
ssh -L 3001:127.0.0.1:3001 <user>@<server>
```

Then open <http://localhost:3001> and log in with `OPENCHAMBER_UI_PASSWORD`. Reach the cli-proxy-api panel on `CPA_PORT` (8317) the same way.

### Automation (Dagu)

Dagu runs scheduled, deterministic jobs. It is off by default (profile `automation`). `DAGU_PASSWORD` is already set by step 5, and `${STACK_DATA}/dagu` (uid 1000) by step 6. DAG files live in `./dagu`, mounted read-only.

`knowledge-site` (daily at 03:00) builds code graphs, README mind maps and a CodeCharta city for the workspaces, with no LLM. Create the output dir once (job containers run as different users), then start Dagu:

```bash
cd /opt/agent-stack-test/agent
set -a; . ./.env; set +a
sudo mkdir -m 777 "$WORKSPACES_DIR"/.knowledge-site
docker compose --profile automation up -d dagu
```

The UI is on `127.0.0.1:8090` (`DAGU_PORT`); log in with `DAGU_USER` (default `admin`) and `DAGU_PASSWORD`.

Run the job by hand:

```bash
docker compose exec dagu dagu start /dags/knowledge-site.yaml
```

Outputs land in `${WORKSPACES_DIR}/.knowledge-site`. Override the defaults with `-- REPOS="a b" MAPS="a/README.md" INDEX=path`.

### Upgrading from the single-folder layout

If you already run the single-folder layout (everything at the repo root), bring the old project down before `git pull`: the Compose project name changes from the folder name, so the old containers must be stopped and the old override removed first.

```bash
cd /opt/agent-stack-test && docker compose down
(cd knowledge && docker compose down)
docker network rm knowledge-agents knowledge-telemetry
rm -f compose.override.yaml
git pull
mv .env agent/.env
cd agent && docker compose up -d
cd ../knowledge && docker compose up -d
```

Data lives in bind mounts, so nothing is lost.

### Using tb

Put a `.tb` file in the project root. Its first line is the image (see `agent/examples/.tb`). Then:

```bash
tb <cmd>
tb sh -c 'cmd1 | cmd2'   # for pipes
```

- If there is no `.tb`, `tb` uses `TB_IMAGE`. If neither is set, it exits with code 2.
- The command runs as uid 1000. No environment variables are passed through.

## Knowledge stack

Optional second stack: local web services for reading code and notes, code search, telemetry, and MCP servers for the agents. It deploys on its own from `knowledge/` and reuses the agent stack's networks.

Architecture: [docs/knowledge-stack.md](docs/knowledge-stack.md).

### What's in it

`knowledge/compose.yaml` has nine services:

- `graphify-viewer`: Caddy file server for the code maps in `${WORKSPACES_DIR}/.knowledge-site`.
- `codecharta`: CodeCharta visualization.
- `openobserve`: logs, metrics and traces.
- `sourcebot`: code search over the workspaces.
- `postgres` and `redis`: Sourcebot's own database and cache.
- `anytype`: headless Anytype API for agents.
- `graphify-mcp`: Graphify MCP server for the agents, read-only over the generated graph.
- `code-review-graph-mcp`: code-review-graph MCP server for the agents, read-only over the prebuilt graphs.

The four web UIs (`graphify-viewer`, `codecharta`, `openobserve`, `sourcebot`) publish a host loopback port and are reached through `tailscale serve` on the host. The MCP servers and `anytype` publish no port: they are for agents only, on the `knowledge-agents` network. There are no tiles unless you opt in.

### Prerequisites

The agent stack runs first: it owns the `knowledge-agents` and `knowledge-telemetry` networks. `WORKSPACES_DIR` in `knowledge/.env` must be the same workspace the agent stack uses (`/opt/agent-stack-test/workspace`; the example already sets it).

Every bind mount uses `create_host_path: false`, so create the folders before starting (see below).

### Create .env

Copy the example and fill the secrets. `ZO_ROOT_USER_PASSWORD` must be 8-128 characters with a lower-case letter, an upper-case letter, a digit and a special character; the block below appends `aA1!` to guarantee that.

```bash
cd /opt/agent-stack-test/knowledge
cp .env.example .env
chmod 600 .env
ZO=$(openssl rand -base64 12)aA1!
sed -i "s|^ZO_ROOT_USER_PASSWORD=.*|ZO_ROOT_USER_PASSWORD=$ZO|" .env
sed -i "s|^SOURCEBOT_AUTH_SECRET=.*|SOURCEBOT_AUTH_SECRET=$(openssl rand -base64 33)|" .env
sed -i "s|^SOURCEBOT_ENCRYPTION_KEY=.*|SOURCEBOT_ENCRYPTION_KEY=$(openssl rand -base64 24)|" .env
sed -i "s|^SOURCEBOT_DB_PASSWORD=.*|SOURCEBOT_DB_PASSWORD=$(openssl rand -hex 16)|" .env
sed -i "s|^GRAPHIFY_API_KEY=.*|GRAPHIFY_API_KEY=$(openssl rand -hex 32)|" .env
grep -E '^ZO_ROOT_USER_PASSWORD=' .env
```

The last line prints the OpenObserve login password; keep it. `SOURCEBOT_ENCRYPTION_KEY` is exactly 32 characters, and `SOURCEBOT_DB_PASSWORD` is hex so it is safe inside the database URL. Set `SOURCEBOT_AUTH_URL` after you pick the Sourcebot tailnet port, in the tailnet section below.

### Create the folders

The `sourcebot` owner is the uid of the `sourcebot` user in the image; the block reads it from the image.

```bash
set -a; . ./.env; set +a
sudo mkdir -p "$STACK_DATA"/anytype \
              "$STACK_DATA"/sourcebot \
              "$STACK_DATA"/sourcebot-postgres \
              "$STACK_DATA"/sourcebot-redis \
              "$STACK_DATA"/openobserve
mkdir -p "$WORKSPACES_DIR"/.knowledge-site
sb_uid=$(docker run --rm --entrypoint id ghcr.io/sourcebot-dev/sourcebot:v6.1.4 -u sourcebot)
sudo chown 1000 "$STACK_DATA"/anytype "$WORKSPACES_DIR"/.knowledge-site
sudo chown "$sb_uid" "$STACK_DATA"/sourcebot
sudo chown 70   "$STACK_DATA"/sourcebot-postgres
sudo chown 999  "$STACK_DATA"/sourcebot-redis
sudo chown root "$STACK_DATA"/openobserve
```

If the image tag changes, check the uid with `docker run --rm --entrypoint id ghcr.io/sourcebot-dev/sourcebot:v6.1.4 -u sourcebot`.

### Start / stop / pull

Start the stack in the background:

```bash
docker compose up -d
```

Stop it:

```bash
docker compose down
```

Pull the pinned images:

```bash
docker compose pull
```

### Expose the web UIs on the tailnet

Run these on the host, once. Tailscale terminates TLS and proxies to the loopback port. The knowledge site (code maps and mind maps) on 8380:

```bash
tailscale serve --bg --https=8380 http://127.0.0.1:8380
```

CodeCharta on 8381:

```bash
tailscale serve --bg --https=8381 http://127.0.0.1:8381
```

OpenObserve on 8382:

```bash
tailscale serve --bg --https=8382 http://127.0.0.1:8382
```

Sourcebot on 8383:

```bash
tailscale serve --bg --https=8383 http://127.0.0.1:8383
```

Show the current mappings:

```bash
tailscale serve status
```

Remove them all:

```bash
tailscale serve reset
```

These ports are the defaults of `KNOWLEDGE_SITE_PORT`, `CODECHARTA_PORT`, `OPENOBSERVE_PORT` and `SOURCEBOT_PORT`; if you change one in `knowledge/.env`, change the matching `tailscale serve` port too.

Then set Sourcebot's auth URL in `knowledge/.env` to `https://<host>.<tailnet>.ts.net:8383`; the port in the URL is the `<https>` port you chose for Sourcebot above.

### Run the nightly graph job once by hand

The Dagu job `knowledge-site` builds the code maps, mind maps, CodeCharta city and code-review-graph graphs that the viewer pages and the two MCP servers read. Run it once so the graphs exist before you use the MCP servers. From the agent stack:

```bash
cd /opt/agent-stack-test/agent && docker compose exec dagu dagu start /dags/knowledge-site.yaml
```

### Agent MCP endpoints

The agents reach Graphify and code-review-graph over MCP on the `knowledge-agents` network. The ready-made OpenCode config is `agent/examples/opencode.knowledge-mcp.json`; merge its entries into `data/config/openchamber/opencode/opencode.json`. Graphify authenticates with `GRAPHIFY_API_KEY`; code-review-graph has no auth because it publishes no port. `ANYTYPE_API_KEY` goes in the agent stack's `secrets.env` (see Anytype below).

### First run of Anytype

Anytype needs a bot account that you invite to your space. Run once:

```bash
docker exec -it knowledge-anytype anytype auth create bot
```

Invite the bot to its space in the Anytype desktop app, then join with the link:

```bash
docker exec -it knowledge-anytype anytype space join "<link>"
docker exec -it knowledge-anytype anytype auth apikey create agents --all-spaces --read-write
```

Put the key in the agent-stack `secrets.env` as `ANYTYPE_API_KEY`.

Install the Anytype notes skill into openchamber (from the agent stack, with `.env` loaded):

```bash
sudo install -d -o 1000 -g 1000 "$AGENT_CONFIG_DIR"/openchamber/opencode/skills
sudo cp -r ../knowledge/skills/anytype-notes "$AGENT_CONFIG_DIR"/openchamber/opencode/skills/
sudo chown -R 1000:1000 "$AGENT_CONFIG_DIR"/openchamber/opencode
docker compose up -d
```

### Muximux tiles (opt-in)

Tiles are off by default. To turn them on:

1. `cp examples/compose.muximux.yaml compose.override.yaml` in `knowledge/`. The override is git-ignored.
2. Redeploy. Muximux finds the tiles by discovery on the `apps` network.
3. Bookmark a tile as `https://<host>.<tailnet>.ts.net/#<slug>`, for example `#knowledge-site`, `#codecharta`, `#openobserve`, `#sourcebot`.

### Deploy checks

- Both networks exist: `knowledge-agents` and `knowledge-telemetry`.
- Both stacks deploy, either in Dockhand (compose paths `agent/compose.yaml` and `knowledge/compose.yaml`) or with plain `docker compose`. A git-ignored `compose.override.yaml` is not in the clone, so it must be placed in Dockhand's stack folder.
- The four web UIs answer on their tailnet URLs (`tailscale serve status` shows 8380-8383).
- Sourcebot indexes the workspaces and answers a search.
- The two MCP servers connect from openchamber.
- `docker exec <openchamber container> wget -qO- http://anytype:31012` answers, and an agent's test note shows on the phone.
- `docker version` works from openchamber.
- Dagu (TLS to dind) runs `knowledge-site`, the job produces `crg/<repo>/graph.html`, Code maps shows its output, and CodeCharta links open the maps.
- From a container in dind, `openobserve:5080` resolves. If not, add `extra_hosts` with OpenObserve's IP on `knowledge-telemetry`, and document it here.

## Testing

The CI jobs run these commands; run them from the named directory.

From `agent/`. Shellcheck the scripts:

```bash
cd agent && shellcheck bin/tb bin/preflight test/tb.sh test/compose-rules.sh test/dagu-e2e.sh
```

The `tb` unit tests:

```bash
cd agent && sh test/tb.sh
```

Compose config renders, with the example `.env`:

```bash
cd agent && cp .env.example .env && docker compose config -q
```

The compose network and port rules:

```bash
cd agent && sh test/compose-rules.sh
```

The Dagu DAG validates:

```bash
cd agent
docker run --rm -v "$PWD/dagu:/dags:ro" ghcr.io/dagucloud/dagu:2.28.1 dagu validate /dags/knowledge-site.yaml
```

The DAG end-to-end test (CI-only: needs `RUNNER_TEMP` and a Docker daemon):

```bash
cd agent && sh test/dagu-e2e.sh
```

From `knowledge/`. Shellcheck the scripts:

```bash
cd knowledge && shellcheck test/*.sh code-review-graph/entrypoint.sh
```

Compose config renders, with the example `.env`:

```bash
cd knowledge && cp .env.example .env && docker compose config -q
```

The network, label and image rules:

```bash
cd knowledge && sh test/rules.sh
```

The index page validates:

```bash
cd knowledge && npx -y html-validate@11.26.0 site/index.html
```

The smoke test (CI-only: needs Docker; CI points `.env` at `$RUNNER_TEMP` paths first):

```bash
cd knowledge
cp .env.example .env
sed -i "s|^STACK_DATA=.*|STACK_DATA=$RUNNER_TEMP/data|" .env
sed -i "s|^WORKSPACES_DIR=.*|WORKSPACES_DIR=$RUNNER_TEMP/ws|" .env
sed -i 's|^SOURCEBOT_AUTH_URL=.*|SOURCEBOT_AUTH_URL=http://127.0.0.1:8383|' .env
sh test/smoke.sh
```

The three built images:

```bash
cd knowledge && docker compose build anytype graphify-mcp code-review-graph-mcp
```

CI also runs each image (`anytype --version`, `graphify-mcp --help`, `code-review-graph serve --help`) and greps the output. Secrets are scanned by `gitleaks` as a GitHub Action, so there is no local command.

## Design

- **Two stacks, two deploys.** `agent/` runs the UI, model gateway and build daemon; `knowledge/` runs the readers, search and MCP servers. The agent stack owns the shared networks.
- **Four agent services, one job each.** The UI, model provider, gateway and build daemon update and restart separately. litellm tries the goat models first and falls back to cpa.
- **Throwaway build containers on a nested daemon.** Builds run in `docker run --rm` containers on a daemon inside a Sysbox container; the `docker` service is not privileged. TLS on 2376 only, client certs read-only in `openchamber` only, `.git` read-only in `tb`, and the Docker API on its own network.
- **Ports on 127.0.0.1 only.** The host port is configurable, the loopback address is not.
- **Never on `apps`.** openchamber, litellm, cli-proxy-api, docker (dind), anytype, dagu and the MCP servers never get tiles.
- **`create_host_path: false`.** A typo in a path fails at start instead of silently creating an empty folder.
- **Three keys in compose, the rest in `secrets.env`.** `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY` live in `.env`; everything else goes in the untracked `secrets.env`.
- **Out of scope:** per-session containers, queues, Coder, Dagger, per-project toolchains.

The knowledge stack keeps Sourcebot search-only, with its own Postgres and Redis; the four web UIs publish loopback ports for `tailscale serve`; the MCP servers are agents-only on `knowledge-agents` with no ports and no tiles; images are pinned; OpenObserve telemetry is off (`ZO_TELEMETRY=false`); and nothing scheduled has an LLM step (Dagu jobs are deterministic).

Per-stack architecture docs: [docs/agent-stack.md](docs/agent-stack.md) and [docs/knowledge-stack.md](docs/knowledge-stack.md).

## License

AGPL-3.0, see [LICENSE](LICENSE).
