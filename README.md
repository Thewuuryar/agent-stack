# agent-stack

One Compose host that runs four services: `openchamber` (agent UI), `cli-proxy-api` (model provider, "cpa"), `litellm` (model gateway with provider fallback) and `docker` (Docker-in-Docker on Sysbox).
Builds run in throwaway containers through the `tb` script, not on the host.

## Prerequisites

- Linux host with Docker Engine and Docker Compose 2.24+.
- Sysbox installed (the `sysbox-runc` runtime).
- A kernel with idmapped mounts, so uid 1000 maps correctly.

## Setup

Every bind mount in `compose.yaml` uses `create_host_path: false`, so create all folders first. First copy `.env.example` to `.env` and edit it (step 1 below), then load it so the folders use your `STACK_DATA` and `AGENT_CONFIG_DIR`.

```sh
set -a; . ./.env; set +a
mkdir -p "$STACK_DATA"/docker-certs/client \
         "$STACK_DATA"/docker \
         "$STACK_DATA"/openchamber/local \
         "$STACK_DATA"/openchamber/cache \
         "$STACK_DATA"/openchamber/ssh \
         "$STACK_DATA"/dagu
mkdir -p "$AGENT_CONFIG_DIR"/openchamber \
         "$AGENT_CONFIG_DIR"/plans \
         "$AGENT_CONFIG_DIR"/cliproxyapi/auths \
         "$AGENT_CONFIG_DIR"/litellm
sudo chown -R 1000:1000 "$AGENT_CONFIG_DIR"/openchamber \
         "$AGENT_CONFIG_DIR"/plans \
         "$STACK_DATA"/openchamber \
         "$STACK_DATA"/dagu
sudo chmod 700 "$STACK_DATA"/openchamber/ssh
```

The openchamber image runs as uid 1000; its folders must be owned by that uid, or the container exits with `EACCES` and restarts in a loop.

`WORKSPACES_DIR` must also exist. It is mounted at the same path in `openchamber` and `docker`.

1. `cp .env.example .env`, then edit it (do this before the `mkdir` block above): `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY`, `CPA_API_KEY`, `STACK_DATA`, `AGENT_CONFIG_DIR`, `WORKSPACES_DIR`.
2. Create `${AGENT_CONFIG_DIR}/cliproxyapi/config.yaml` yourself, following the cli-proxy-api documentation. It must exist before start, because compose will not create it.
3. `cp examples/litellm/config.yaml "$AGENT_CONFIG_DIR"/litellm/` and replace the placeholder model names, ids and base URL.
4. Optional: `${AGENT_CONFIG_DIR}/secrets.env` is loaded by `openchamber` and `litellm` if present. Put provider keys there, for example `COMMANDCODE_API_KEY`, which the example litellm config reads.
5. Run `bin/preflight` after loading `.env`; it must print `ok`.
6. `docker compose up -d`

Ports are bound to loopback. Optional host ports in `.env`: `OPENCHAMBER_PORT` (default 3001, openchamber), `CPA_PORT` (default 8317, cli-proxy-api API and panel) and `CPA_OAUTH_PORT` (default 54545, cli-proxy-api OAuth callback).

## Automation (Dagu)

Dagu runs scheduled, deterministic jobs. It is off by default (profile `automation`) and needs `DAGU_PASSWORD` in `.env` and `${STACK_DATA}/dagu` (uid 1000, see Setup). DAG files live in `./dagu`, mounted read-only.

```sh
docker compose --profile automation up -d dagu
```

The UI is on `127.0.0.1:8090` (`DAGU_PORT`); log in with `DAGU_USER` (default `admin`) and `DAGU_PASSWORD`.

`knowledge-site` (daily at 03:00) builds code graphs, README mind maps and a CodeCharta city for the workspaces, with no LLM. Create the output dir once with `mkdir -m 777 "$WORKSPACES_DIR/.knowledge-site"` (job containers run as different users). Run it by hand:

```sh
docker compose exec dagu dagu start /dags/knowledge-site.yaml
```

Outputs land in `${WORKSPACES_DIR}/.knowledge-site`. Override the defaults with `-- REPOS="a b" MAPS="a/README.md" INDEX=path`.

## Knowledge stack

Optional: Anytype notes for the agents, plus telemetry. See [knowledge/README.md](knowledge/README.md) for the services. To wire it into openchamber:

1. `cp examples/compose.knowledge.yaml compose.override.yaml` (git-ignored). It puts `openchamber` on `knowledge-agents` and `docker` on `knowledge-telemetry`; create both networks first with `docker network create --internal`.
2. Merge `examples/opencode.anytype-mcp.json` into `${AGENT_CONFIG_DIR}/openchamber/opencode/opencode.json`.
3. Add `ANYTYPE_API_KEY` to `${AGENT_CONFIG_DIR}/secrets.env`.
4. `mkdir -p "$AGENT_CONFIG_DIR"/openchamber/opencode/skills && cp -r knowledge/skills/anytype-notes "$AGENT_CONFIG_DIR"/openchamber/opencode/skills/`

## Docker CLI in openchamber

The openchamber image has no Docker CLI. Install the static client once, from inside the openchamber container:

1. Download a 29.x tarball for your architecture from <https://download.docker.com/linux/static/stable/x86_64/> (pick the arch directory, then the 29.x file).
2. Extract the `docker` binary into `~/.local/bin`.
3. Copy `bin/tb` from this repo into `~/.local/bin`.

This survives restarts because the `openchamber/local` mount covers `~/.local`.

## Using tb

Put a `.tb` file in the project root. Its first line is the image (see `examples/.tb`). Then:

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
- **Dagu holds the dind client certs:** never on `apps`, no tile; jobs are deterministic, no LLM steps.
- **Never on `apps`.** openchamber, litellm, cli-proxy-api, docker (dind), anytype and dagu never join `apps` and never get `muximux.*` labels.
- **No toolchains in this repo.** Per-project images or devcontainers are separate, later work.
- **`create_host_path: false`.** A typo in a path fails at start instead of silently creating an empty folder.
- **Three keys in compose, plus optional `secrets.env`.** `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY` live in `.env`. Everything else (such as `COMMANDCODE_API_KEY`) goes in `secrets.env`, which is not tracked in git.
- **Ports on 127.0.0.1 only.** The host port is configurable, the loopback address is not. Reach the stack remotely through a host VPN or tunnel.
- **gVisor later, not Kata.** The openchamber container has no `/dev/kvm`, which Kata needs.
- **Out of scope:** per-session containers, queues, Coder, Dagger.

## Deploy checks

Not yet run; do these after the first `docker compose up -d`.

- The `docker` service starts without `--privileged`.
- `docker version` from inside openchamber works over TLS.
- `tb touch x && ls -n x` shows uid 1000 on the host.
- litellm switches to the cpa model when goat returns its quota error.

## License

AGPL-3.0, see [LICENSE](LICENSE).
