# agent-stack

One Compose host that runs four services: `openchamber` (agent UI), `cli-proxy-api` (model provider, "cpa"), `litellm` (model gateway with provider fallback) and `docker` (Docker-in-Docker on Sysbox).
Builds run in throwaway containers through the `tb` script, not on the host.

The repo has two stacks: `agent/` (this guide) and `knowledge/` (optional; see [knowledge/README.md](knowledge/README.md)).

## Layout

| Path | What |
|---|---|
| `/opt/agent-stack-test/agent` | agent compose and `.env` |
| `/opt/agent-stack-test/data` | persistent data (`STACK_DATA`) |
| `/opt/agent-stack-test/data/config` | config: openchamber, plans, cliproxyapi, litellm, `secrets.env` (`AGENT_CONFIG_DIR`) |
| `/opt/agent-stack-test/workspace` | project checkouts, mounted at the same path in openchamber and docker (`WORKSPACES_DIR`) |

`data/` and `workspace/` are git-ignored.

## Install on Ubuntu

Ubuntu 22.04 or 24.04, amd64 or arm64, run as a normal user with sudo. Run the blocks in order.

### 1. Check the kernel

Sysbox and the uid 1000 mapping need idmapped mounts, kernel 5.12 or newer. Stock 22.04 and 24.04 kernels qualify.

```bash
uname -r
```

### 2. Install Docker Engine and Compose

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

### 3. Install Sysbox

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

### 4. Clone the repo

```bash
sudo mkdir -p /opt/agent-stack-test
sudo chown "$USER":"$USER" /opt/agent-stack-test
git clone https://github.com/Thewuuryar/agent-stack.git /opt/agent-stack-test
cd /opt/agent-stack-test/agent
```

All later blocks run from `/opt/agent-stack-test/agent`.

### 5. Create .env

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

### 6. Create the folders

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

### 7. Configure cli-proxy-api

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

### 8. Configure litellm

Copy the example, then replace the placeholder model names, ids and base URL.

```bash
cp examples/litellm/config.yaml "$AGENT_CONFIG_DIR"/litellm/config.yaml
${EDITOR:-nano} "$AGENT_CONFIG_DIR"/litellm/config.yaml
```

### 9. Provider keys (optional)

`openchamber` and `litellm` load `data/config/secrets.env` if it exists. Put provider keys there, one `NAME=value` per line, for example `COMMANDCODE_API_KEY`, which the example litellm config reads.

```bash
install -m 600 /dev/null "$AGENT_CONFIG_DIR"/secrets.env
${EDITOR:-nano} "$AGENT_CONFIG_DIR"/secrets.env
```

### 10. Start

```bash
bin/preflight
docker compose pull
docker compose up -d
docker compose ps
```

`bin/preflight` must print `ok`. All four services should show `running`.

### 11. Docker CLI and tb in openchamber

The openchamber image has no Docker CLI. This puts the static client and `tb` in `data/openchamber/local/bin`, which is `~/.local/bin` in the container, so they survive restarts.

```bash
DOCKER_CLI_VERSION=29.10.1
curl -fsSL "https://download.docker.com/linux/static/stable/$(uname -m)/docker-${DOCKER_CLI_VERSION}.tgz" | tar -xz -C /tmp docker/docker
sudo install -o 1000 -g 1000 -m 755 /tmp/docker/docker "$STACK_DATA"/openchamber/local/bin/docker
sudo install -o 1000 -g 1000 -m 755 bin/tb "$STACK_DATA"/openchamber/local/bin/tb
rm -rf /tmp/docker
```

### 12. Check the deploy

```bash
docker compose exec openchamber sh -c 'export PATH="$HOME/.local/bin:$PATH"; docker version'
docker compose exec -w "$WORKSPACES_DIR" openchamber sh -c 'export PATH="$HOME/.local/bin:$PATH"; git init -q tb-check && cd tb-check && echo alpine > .tb && tb touch x && ls -n x'
sudo rm -rf "$WORKSPACES_DIR"/tb-check
git status --short
```

`docker version` shows a Server section (TLS to the nested daemon works). `ls -n x` shows uid 1000. `git status --short` prints nothing (data and workspace are ignored). Still a manual check: litellm switches to the cpa model when goat returns its quota error.

### 13. Open the UI

Ports are bound to 127.0.0.1 only. From your own machine (replace `<user>@<server>`):

```bash
ssh -L 3001:127.0.0.1:3001 <user>@<server>
```

Then open <http://localhost:3001> and log in with `OPENCHAMBER_UI_PASSWORD`. Reach the cli-proxy-api panel on `CPA_PORT` (8317) the same way.

## Automation (Dagu)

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

## Knowledge stack

Optional: Anytype notes for the agents, plus telemetry. See [knowledge/README.md](knowledge/README.md) for the services. In `knowledge/.env`, `WORKSPACES_DIR` must be `/opt/agent-stack-test/workspace` (the example already has it). To wire it into openchamber, run from `/opt/agent-stack-test/agent` with `.env` loaded:

```bash
sudo install -d -o 1000 -g 1000 "$AGENT_CONFIG_DIR"/openchamber/opencode/skills
sudo cp -r ../knowledge/skills/anytype-notes "$AGENT_CONFIG_DIR"/openchamber/opencode/skills/
sudo chown -R 1000:1000 "$AGENT_CONFIG_DIR"/openchamber/opencode
docker compose up -d
```

The agent stack creates the `knowledge-agents` and `knowledge-telemetry` networks; start it before the knowledge stack, then `cd ../knowledge && docker compose up -d`. Then, by hand:

- Merge `agent/examples/opencode.anytype-mcp.json` into `data/config/openchamber/opencode/opencode.json`.
- Add `ANYTYPE_API_KEY` to `data/config/secrets.env`.

## Upgrading from the single-folder layout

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

## Using tb

Put a `.tb` file in the project root. Its first line is the image (see `agent/examples/.tb`). Then:

```sh
tb <cmd>
tb sh -c 'cmd1 | cmd2'   # for pipes
```

- If there is no `.tb`, `tb` uses `TB_IMAGE`. If neither is set, it exits with code 2.
- The command runs as uid 1000. No environment variables are passed through.

## Design

- **Four services.** Each has one job and its own image, so the UI, model provider, gateway and build daemon can be updated or restarted separately.
- **litellm: goat, then cpa.** CommandCode "goat" API models are used first. When goat tokens run out, litellm falls back to the cpa models. Model routing is configured inside openchamber, which talks to litellm.
- **Throwaway build containers on a nested daemon.** Builds run in `docker run --rm` containers on a daemon inside a Sysbox container. The `docker` service is not privileged.
- **TLS on 2376 only, never 2375.** A plain Docker API reachable from a build container could be used to start a container that remounts `.git` writable. Client certs are mounted read-only into `openchamber` only.
- **`.git` read-only in `tb`.** This stops build and install scripts from rewriting hooks or config. It does not stop the agent itself, which holds the client certs and can talk to the daemon directly.
- **Docker API on its own network.** Only openchamber and dagu share `docker-api` with the build daemon; litellm and cli-proxy-api can't reach the Docker API.
- **Two folders, no override.** The agent stack owns the knowledge networks (fixed names); the knowledge stack joins them as external.
- **Dagu holds the dind client certs:** never on `apps`, no tile; jobs are deterministic, no LLM steps.
- **Never on `apps`.** openchamber, litellm, cli-proxy-api, docker (dind), anytype and dagu never join `apps` and never get `muximux.*` labels.
- **No toolchains in this repo.** Per-project images or devcontainers are separate, later work.
- **`create_host_path: false`.** A typo in a path fails at start instead of silently creating an empty folder.
- **Three keys in compose, plus optional `secrets.env`.** `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY` live in `.env`. Everything else (such as `COMMANDCODE_API_KEY`) goes in `secrets.env`, which is not tracked in git.
- **Ports on 127.0.0.1 only.** The host port is configurable, the loopback address is not. Reach the stack remotely through a host VPN or tunnel.
- **gVisor later, not Kata.** The openchamber container has no `/dev/kvm`, which Kata needs.
- **Out of scope:** per-session containers, queues, Coder, Dagger.

## License

AGPL-3.0, see [LICENSE](LICENSE).
