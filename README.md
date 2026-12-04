# agent-stack

A self-hosted Docker Compose stack for running AI coding agents with a web UI, where builds and tests run in an isolated container instead of next to your credentials. Licensed AGPL-3.0.

## What it is

| Service | Role |
|---|---|
| `openchamber` | Web UI plus OpenCode. Where you and the agents work. |
| `cli-proxy-api` | Turns provider subscription logins into an OpenAI-style API. Required. |
| `litellm` | Routes model requests (from OpenChamber) to `cli-proxy-api`. |
| `toolbox` | The only custom image (`toolbox/`). Runs under the `sysbox-runc` runtime with its own `dockerd`. Agents run builds and tests in it over SSH with `tb <cmd>`. |

```
 you ──(VPN/tunnel)──> 127.0.0.1:3001 openchamber ──> litellm ──> cli-proxy-api ──> providers
                                │                     (default network)
                                └── ssh (toolbox network) ──> toolbox (sysbox, own dockerd)
                                                              no route to cli-proxy-api
```

## Security model

- **No credentials in the toolbox.** It gets no keys, no tokens, only the workspaces and one SSH public key.
- **Sysbox.** The toolbox runs under `sysbox-runc`, so its Docker daemon is nested and not the host's.
- **Network split.** The toolbox is only on the `toolbox` network, not on `default`, so it cannot reach `cli-proxy-api` or `litellm`. `openchamber` is on both networks.
- **Read-only `.git`.** Inside the toolbox every `.git` is remounted read-only, so a build script cannot plant hooks that later run in OpenChamber (see [How `tb` works](#how-tb-works)).
- **Loopback-only ports.** All published ports bind to `127.0.0.1`. Reach them remotely through your own VPN or tunnel.
- **`${AGENT_CONFIG_DIR}` holds secrets:** the OpenChamber auth files, `secrets.env`, and `cliproxyapi/auths` (provider logins). If you version that folder in git, start from:

```gitignore
secrets.env
openchamber/
cliproxyapi/auths/
```

(`openchamber/` is ignored as a whole because its auth files live there; list the files you do want to track with `!` rules.)

## Prerequisites

- Docker with Compose 2.24+ (needed for `env_file` with `required: false`).
- The [sysbox](https://github.com/nestybox/sysbox) runtime installed on the host.

## Setup

```sh
git clone <this repo> && cd agent-stack
export STACK_DATA=/srv/agent-stack          # any absolute path; use the same value in .env
export AGENT_CONFIG_DIR=$STACK_DATA/config

# 1. Folders (uid/gid 1000 = the openchamber user in both containers)
install -d -o 1000 -g 1000 \
  $STACK_DATA/openchamber/{local,cache,ssh,workspaces} \
  $STACK_DATA/openchamber/local/{bin,share/opencode/worktree} \
  $AGENT_CONFIG_DIR/{openchamber,plans}
chown -R 1000:1000 $STACK_DATA/openchamber    # install -d only chowns the leaf dirs
install -d $STACK_DATA/toolbox/hostkeys \
  $AGENT_CONFIG_DIR/litellm $AGENT_CONFIG_DIR/cliproxyapi/auths

# 2. Example configs
cp examples/litellm/config.yaml      $AGENT_CONFIG_DIR/litellm/config.yaml
cp examples/cliproxyapi/config.yaml  $AGENT_CONFIG_DIR/cliproxyapi/config.yaml
# optional: cp examples/secrets.env.example $AGENT_CONFIG_DIR/secrets.env
# Edit both: set the model, and make cliproxyapi's api-keys entry equal CPA_API_KEY.

# 3. Toolbox SSH key: private key stays in OpenChamber, public key goes to the toolbox
ssh-keygen -t ed25519 -N '' -f $STACK_DATA/openchamber/ssh/id_ed25519
install -m 644 $STACK_DATA/openchamber/ssh/id_ed25519.pub $STACK_DATA/toolbox/authorized_keys
cat > $STACK_DATA/openchamber/ssh/config <<'EOF'
Host toolbox
  User openchamber
  IdentityFile ~/.ssh/id_ed25519
  StrictHostKeyChecking accept-new
EOF
chown -R 1000:1000 $STACK_DATA/openchamber/ssh

# 4. Client wrapper (shows up as ~/.local/bin/tb inside OpenChamber)
install -m 755 -o 1000 -g 1000 client/tb $STACK_DATA/openchamber/local/bin/tb

# 5. Keys and start
cp .env.example .env     # set STACK_DATA/AGENT_CONFIG_DIR if not default, fill the three keys
docker compose up -d
```

The container user is `openchamber` (uid 1000) and sshd listens on the default port 22 on the `toolbox` network; `Host toolbox` resolves through Compose DNS. Host keys are created on first start in `$STACK_DATA/toolbox/hostkeys/`. Log in to your providers through `cli-proxy-api` (credentials end up in `cliproxyapi/auths`; the OAuth callback uses `CPA_OAUTH_PORT`), then open `http://127.0.0.1:3001`.

## Variables

Set in `.env` (copied from `.env.example`). Commented-out entries there show the defaults.

| Variable | Default | Meaning |
|---|---|---|
| `STACK_DATA` | `/opt/agent-stack` | Host directory for all stack data (workspaces, SSH keys, toolbox state). Use an absolute path. |
| `AGENT_CONFIG_DIR` | `$STACK_DATA/config` | Host directory for config: `openchamber/`, `litellm/`, `cliproxyapi/`, `plans/`, `secrets.env`. |
| `TOOLBOX_IMAGE` | `ghcr.io/<owner>/agent-stack-toolbox:latest` (exact value in `compose.yaml`) | Toolbox image to pull, or the tag used by `docker compose build toolbox`. |
| `TOOLBOX_MEM_LIMIT` | `12g` | Memory limit of the toolbox container. |
| `OPENCHAMBER_PORT` | `3001` | Host loopback port for the OpenChamber UI. |
| `CPA_PORT` | `8317` | Host loopback port for the CLIProxyAPI API and panel. |
| `CPA_OAUTH_PORT` | `54545` | Host loopback port for the CLIProxyAPI OAuth callback. |
| `TZ` | `UTC` | Timezone for all containers. |
| `OPENCHAMBER_UI_PASSWORD` | empty | Password for the OpenChamber web UI. Secret. |
| `LITELLM_MASTER_KEY` | empty | LiteLLM master key, shared by OpenChamber and LiteLLM. Secret. |
| `CPA_API_KEY` | empty | CLIProxyAPI client key, shared by OpenChamber and LiteLLM; must match `api-keys` in the cliproxyapi config. Secret. |

**Optional `${AGENT_CONFIG_DIR}/secrets.env`:** plain `KEY=value` lines (no quotes, no `export`), passed to both `openchamber` and `litellm` (LiteLLM configs can use `os.environ/<NAME>`). Use it for extra provider or tool keys; see `examples/secrets.env.example`. The file may be absent. Never commit it.

## The GHCR image

CI builds the toolbox on every push and pull request and, on pushes to `main`, pushes `ghcr.io/<owner>/agent-stack-toolbox` tagged `latest` and `sha-<short>`. A package pushed to GHCR for the first time is private: make it public in the package settings, or set `TOOLBOX_IMAGE` to an image you can pull, or build locally with `docker compose build toolbox`.

Rollback: set `TOOLBOX_IMAGE` to an older `sha-<short>` tag and run `docker compose up -d toolbox`.

## Using a Git-based deployer (e.g. Dockhand)

- Use absolute paths for `STACK_DATA` (and `AGENT_CONFIG_DIR`), since there is no checkout to be relative to.
- Store `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY` as the deployer's secrets, not in git.
- Do the setup steps above (folders, keys, examples) on the host once; the deployer only runs Compose.
- The named volumes `toolbox-home` and `toolbox-docker` are prefixed by the stack/project name (`<project>_toolbox-home`, ...).

## Migrating from a `./`-relative layout

Move the config to `$AGENT_CONFIG_DIR`:

- `./openchamber/config` -> `$AGENT_CONFIG_DIR/openchamber`
- `./litellm/*` -> `$AGENT_CONFIG_DIR/litellm/`
- `./cliproxyapi/*` -> `$AGENT_CONFIG_DIR/cliproxyapi/`
- optional keys -> `$AGENT_CONFIG_DIR/secrets.env`

Plans were not mounted before and are lost when the container is recreated. Copy them out **before the first redeploy**:

```sh
docker compose cp openchamber:/home/openchamber/.opencode/plan $AGENT_CONFIG_DIR/plans
```

## How `tb` works

`tb <cmd>` (from `client/tb`) SSHes to the toolbox and runs `<cmd>` there in the same folder through `tb-run`. For pipes or `&&`, use `tb bash -c '...'`.

`.git` protection: the toolbox entrypoint runs a loop every 30 s that bind-mounts each `.git` under the workspaces and worktrees read-only. `tb-run` waits up to 60 s for the nearest `.git` to be read-only, then refuses with **exit code 77** and points to `/var/log/tb-protect-git.log` (inside the toolbox). On some kernels the remount may not work under sysbox; then every `tb` exits 77, so check that log.

Nightly cleanup runs from the host cron (`toolbox/reset.sh` prunes the toolbox's containers and images, skipping if an SSH session is open; `--deep` also rebuilds the image and deletes the toolbox volumes):

```cron
0 4 * * 1-6 /path/to/agent-stack/toolbox/reset.sh >>/var/log/toolbox-reset.log 2>&1
0 4 * * 0   /path/to/agent-stack/toolbox/reset.sh --deep >>/var/log/toolbox-reset.log 2>&1
```

`reset.sh` runs Compose in the directory containing `compose.yaml` (the parent of its own folder); set `STACK_REPO_DIR` to override.
