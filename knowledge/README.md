# knowledge

Optional second stack: local web services for reading code and notes, plus telemetry. It is separate from the root stack and deploys on its own.

## What's in it

`compose.yaml` has 8 services:

- `graphify-viewer`: Caddy file server for the code maps in `${WORKSPACES_DIR}/.knowledge-site`.
- `codecharta`: CodeCharta visualization.
- `openobserve`: logs, metrics and traces.
- `sourcebot`: code search over the workspaces, with its own `postgres` and `redis`.
- `sourcebot-gate`: the only way in to Sourcebot.
- `anytype`: headless Anytype API for agents. Not a web UI.

Sourcebot's Postgres and Redis make up the rest of the 8 containers.

No ports are published. When you opt in (see Muximux tiles), 4 tiles appear under Explore: Code maps (`graphify-viewer`, slug `knowledge-site`), CodeCharta, OpenObserve and Sourcebot (through the gate).

## Prerequisites

Every bind mount uses `create_host_path: false`, so create the folders first.

1. `cp .env.example .env` and edit it. The OpenObserve password needs 8-128 characters with a lower-case letter, an upper-case letter, a digit and a special character. Generate the Sourcebot secrets with the commands in `.env.example`. `SOURCEBOT_AUTH_URL` must be the real URL of the tile, and a valid URL.
2. Create the networks and folders:

```sh
set -a; . ./.env; set +a
docker network create --internal knowledge-agents
docker network create --internal knowledge-telemetry
sudo mkdir -p "$STACK_DATA"/anytype \
              "$STACK_DATA"/sourcebot \
              "$STACK_DATA"/sourcebot-postgres \
              "$STACK_DATA"/sourcebot-redis \
              "$STACK_DATA"/openobserve
mkdir -p "$WORKSPACES_DIR"/.knowledge-site
sudo chown 1000 "$STACK_DATA"/anytype "$WORKSPACES_DIR"/.knowledge-site
sudo chown 1500 "$STACK_DATA"/sourcebot
sudo chown 70   "$STACK_DATA"/sourcebot-postgres
sudo chown 999  "$STACK_DATA"/sourcebot-redis
sudo chown root "$STACK_DATA"/openobserve
```

The `sourcebot` owner is the uid of the `sourcebot` user in the image. CI prints it; check it with `docker run --rm --entrypoint id ghcr.io/sourcebot-dev/sourcebot:v6.1.4 -u sourcebot` if the image tag changes.

## Deploy in Dockhand

Create a git stack from this repo. Set the compose path to `knowledge/compose.yaml` and paste your `.env` into the stack's environment.

## Muximux tiles (opt-in)

Tiles are off by default. To turn them on:

1. `cp examples/compose.muximux.yaml compose.override.yaml` in this folder. The override is git-ignored.
2. Redeploy. Muximux finds the tiles by discovery on the `apps` network.
3. Bookmark a tile as `https://<host>.<tailnet>.ts.net/#<slug>`, for example `#knowledge-site`, `#codecharta`, `#openobserve`, `#sourcebot`.

## First run of Anytype

Anytype needs a bot account that you invite to your space. Run once:

```sh
docker exec -it knowledge-anytype anytype auth create bot
```

Invite the bot to its space in the Anytype desktop app, then join with the link:

```sh
docker exec -it knowledge-anytype anytype space join "<link>"
docker exec -it knowledge-anytype anytype auth apikey create agents --all-spaces --read-write
```

Put the key in the agent-stack `secrets.env` as `ANYTYPE_API_KEY`.

## Fallback when a tile breaks behind `/proxy/<slug>/`

Some apps don't work under a path prefix. For that tile, in `compose.override.yaml`:

1. Publish a loopback port: `ports: ["127.0.0.1:<p>:<container port>"]`.
2. Run `tailscale serve --bg --https=<p> http://127.0.0.1:<p>`.
3. Set the label `muximux.app.proxy: "false"`.

## Design

- **Never on `apps`.** openchamber, litellm, cli-proxy-api, docker (dind), anytype and dagu never join `apps` and never get `muximux.*` labels.
- **Tiles only through the override.** `compose.yaml` itself has no `apps` network and no labels.
- **No host ports.** Reach the services through Muximux, or the fallback above.
- **No Docker certs.** Nothing here holds the Docker client certs.
- **Sourcebot: search only, cut off from the internet.** It sits on an internal network with Postgres and Redis. The gate is the only bridge, and it sets a CSP so the page only talks to itself.
- **`ZO_TELEMETRY=false`.** OpenObserve does not phone home.
- **Telemetry content rule for tetera.** No prompts, replies, tool arguments, tokens, keys, user names or emails. tetera's auditor stays.
- **Nothing that runs on its own has an LLM step.** Scheduled jobs are deterministic.
- **Images pinned.** Every image has an exact tag.

## Security

- Muximux's socket proxy can read container environment variables. Keep its login on and reach it over the tailnet only.
- OpenObserve OSS gives every user full access. Treat every login as admin.

## Deploy checks

Not yet run.

- Both networks exist: `knowledge-agents` and `knowledge-telemetry`.
- Both stacks deploy in Dockhand: compose paths `compose.yaml` and `knowledge/compose.yaml`.
- Dockhand picks up the git-ignored `compose.override.yaml` next to each compose file. It isn't in the clone, so it must be placed in Dockhand's stack folder. If Dockhand can't, deploy that stack with plain `docker compose`.
- The four tiles under Explore open. Note any that need the fallback.
- Sourcebot indexes the workspaces and answers a search. Browser devtools show no requests to other hosts.
- `docker exec <openchamber container> wget -qO- http://anytype:31012` answers, and an agent's test note shows on the phone.
- `docker version` works from openchamber after the `docker-api` change.
- Dagu (TLS to dind) runs `knowledge-site`, Code maps shows its output, and CodeCharta links open the maps.
- From a container in dind, `openobserve:5080` resolves. If not, add `extra_hosts` with OpenObserve's IP on `knowledge-telemetry`, and document it here.
