# Public `agent-stack` repository: generic OpenChamber + LiteLLM + cli-proxy-api + toolbox stack

Goal: Publish the owner's self-hosted agent stack as a generic public repository (AGPL-3.0) that anyone can deploy, with every personal value moved out to host folders and deploy-time variables.
Branch: agent/agent-stack-init (in `/home/openchamber/workspaces/agent-stack`).

Context:
- **What the stack is.** It has four services:
  - `openchamber`: stock image `ghcr.io/openchamber/openchamber:latest`, the web UI and OpenCode.
  - `cli-proxy-api`: stock image `eceasy/cli-proxy-api:latest`. It turns provider subscription logins into an API. It is required, not optional.
  - `litellm`: `ghcr.io/berriai/litellm:1.111.1`, which routes models.
  - `toolbox`: the only custom image. It runs under the sysbox runtime with its own `dockerd`, and agents run builds in it over SSH with `tb <cmd>`.

  The owner deploys with Dockhand, a Git-based compose deployer. The README must not depend on Dockhand or any other deployer.
- **Current files.**
  - Toolbox source: `/home/openchamber/workspaces/agent-toolbox/` (`Dockerfile`, `entrypoint.sh`, `sshd.conf`, `reset.sh`, `crontab.txt`, `compose.snippet.yaml`, `README.md`). It is not a git repository. Leave it untouched; the new repo replaces it.
  - The `tb` client: `/home/openchamber/.local/bin/tb`, which runs `ssh -tt toolbox "cd <PWD> && exec <cmd>"`.
  - The live host compose file is `/opt/agent-stack/compose.yaml`. You can't reach it, so here it is, minus comments:
    ```yaml
    services:
      openchamber:
        image: ghcr.io/openchamber/openchamber:latest
        ports: ["127.0.0.1:3001:3000"]        # remote access via host Tailscale
        environment:
          OPENCHAMBER_UI_PASSWORD: ${OPENCHAMBER_UI_PASSWORD}
          CPA_API_KEY: ${CPA_API_KEY}
          COMMANDCODE_API_KEY: ${COMMANDCODE_API_KEY}
          LITELLM_MASTER_KEY: ${LITELLM_MASTER_KEY}
          GH_TOKEN: ${GH_TOKEN:-}
          CONTEXT7_API_KEY: ${CONTEXT7_API_KEY:-}
          EXA_API_KEY: ${EXA_API_KEY:-}
        volumes:
          - ./openchamber/config:/home/openchamber/.config
          - ./openchamber/local:/home/openchamber/.local
          - ./openchamber/cache:/home/openchamber/.cache   # /home/openchamber is root-owned; plugin installs need a writable cache
          - ./openchamber/ssh:/home/openchamber/.ssh
          - ./openchamber/workspaces:/home/openchamber/workspaces
        depends_on: [cli-proxy-api, litellm]
        restart: unless-stopped
        networks: [default, toolbox]
      cli-proxy-api:
        image: eceasy/cli-proxy-api:latest
        ports: ["127.0.0.1:8317:8317", "127.0.0.1:54545:54545"]   # API+panel, Claude OAuth callback; never off-host
        volumes:
          - ./cliproxyapi/config.yaml:/CLIProxyAPI/config.yaml:ro
          - ./cliproxyapi/auths:/root/.cli-proxy-api
        restart: unless-stopped
      litellm:
        image: ghcr.io/berriai/litellm:1.111.1
        command: ["--config", "/app/config.yaml", "--port", "4000"]
        environment:
          LITELLM_MASTER_KEY: ${LITELLM_MASTER_KEY}
          COMMANDCODE_API_KEY: ${COMMANDCODE_API_KEY}
          CPA_API_KEY: ${CPA_API_KEY}
        volumes:
          - ./litellm/config.yaml:/app/config.yaml:ro
          - ./litellm/custom_hooks.py:/app/custom_hooks.py:ro
        depends_on: [cli-proxy-api]
        restart: unless-stopped
      toolbox:
        build: ./toolbox
        runtime: sysbox-runc
        hostname: toolbox
        networks: [toolbox]               # NOT default: no route to cli-proxy-api
        volumes:
          - ./openchamber/workspaces:/home/openchamber/workspaces
          - ./openchamber/workspaces/tetera/.git:/home/openchamber/workspaces/tetera/.git:ro
          - ./toolbox/authorized_keys:/etc/ssh/authorized_keys/openchamber:ro
          - ./toolbox/hostkeys:/etc/ssh/hostkeys
          - toolbox-home:/home/openchamber
          - toolbox-docker:/var/lib/docker
        cpu_shares: 256
        mem_limit: 16g
        pids_limit: 8192
        restart: unless-stopped
    networks: { toolbox: {} }
    volumes: { toolbox-home: {}, toolbox-docker: {} }
    ```
- **Decisions and their reasons:**
  - **No personal data in the repo.** Leave out "tetera" (the owner's project), the owner's provider names (CommandCode, Context7, Exa), hostnames, and keys. A gitleaks check runs in CI.
  - **Data mounts use `${STACK_DATA}`** (default `/opt/agent-stack`), never `./`. Git deployers like Dockhand copy the repo to their own folder, where a `./` path would point at a new, empty directory. With the default value, the owner's data stays where it is.
  - **Code paths stay relative** (`build: ./toolbox`).
  - **Don't set a top-level `name:`.** The owner moves data by hand if volume names change.
  - **Personal config lives in `${AGENT_CONFIG_DIR}`** (default `${STACK_DATA}/config`) and is mounted as folders, without symlinks or a link script:
    - `${AGENT_CONFIG_DIR}/openchamber` → openchamber `/home/openchamber/.config`. This is the whole folder, so it includes OpenCode and OpenChamber config, memory, and the OpenChamber auth files. Those secrets are accepted.
    - `${AGENT_CONFIG_DIR}/plans` → openchamber `/home/openchamber/.opencode/plan`. Today this path isn't mounted at all, so plans are lost whenever the container is recreated.
    - `${AGENT_CONFIG_DIR}/litellm` → litellm `/app/config`, read-only, with `--config /app/config/config.yaml`. `custom_hooks.py`, if present, sits next to `config.yaml`.
    - `${AGENT_CONFIG_DIR}/cliproxyapi/config.yaml` → `/CLIProxyAPI/config.yaml`, read-only, and `${AGENT_CONFIG_DIR}/cliproxyapi/auths` → `/root/.cli-proxy-api`.
  - **Missing mount sources must fail loudly.** Use the long bind syntax with `bind: { create_host_path: false }` for every bind mount. Otherwise Docker creates a root-owned directory, which OpenChamber (uid 1000) can't write to, or a directory where a file was expected, which crashes LiteLLM.
  - **Keys.** The compose file names only three keys, set as deploy-time secrets (Dockhand secrets for the owner): `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY`. Every other key (provider keys, `GH_TOKEN`, MCP keys) comes from an optional `env_file` at `${AGENT_CONFIG_DIR}/secrets.env` (`required: false`) on `openchamber` and `litellm`. This keeps the compose file generic. The toolbox never gets any keys.
  - **Toolbox image.** CI builds it and pushes it to GHCR as `ghcr.io/<owner>/agent-stack-toolbox`, tagged `latest` and `sha-<short>`, using `docker/metadata-action` defaults. Compose uses `image: ${TOOLBOX_IMAGE}` and also keeps `build: ./toolbox` for people who build locally. Rollback means setting `TOOLBOX_IMAGE` to an older `sha-` tag. The owner's GitHub user is the repo owner (`gh repo view --json owner -q .owner.login`).
  - **Toolbox limits.** `mem_limit: ${TOOLBOX_MEM_LIMIT:-12g}`, `cpu_shares: 256`, `pids_limit: 8192`.
  - **Read-only `.git` inside the toolbox.** This replaces the tetera-only mount. A build script in the toolbox, such as a malicious `build.rs`, must not be able to plant git hooks or config that later run in OpenChamber, where the credentials are. The fix has two parts:
    1. A root loop in the toolbox `entrypoint.sh` runs every 30 s. It finds every `.git` directory under `/home/openchamber/workspaces` and every `.git` file (worktrees) under `/home/openchamber/.local/share/opencode/worktree`, and bind-remounts each one read-only over itself.
    2. `tb-run`, a new server-side wrapper, refuses to run a command while the repo's `.git` is still writable, after waiting up to 60 s for the loop.

    There's no off switch. These mounts exist only in the toolbox's mount namespace, so OpenChamber still writes `.git` normally. Worktree `.git` files must be covered too: a worktree's `.git` is a file pointing at the git dir, and a build script could redirect it to a git dir that holds a malicious hook.
  - **Worktrees in the toolbox.** Mount `${STACK_DATA}/openchamber/local/share/opencode/worktree` into the toolbox at `/home/openchamber/.local/share/opencode/worktree`. Without it, `tb` fails in any OpenCode worktree, and the read-only loop can't cover worktrees.
  - **Toolbox Dockerfile.** Keep `RUST_VERSION=1.97.0` as the default, with the comment changed to "match your CI's Rust version". Keep the Tauri/WebKit libraries and `EXTRA_APT`.
  - **Scope.** The toolbox redesign (per-session containers, slots, queue, reaper, `.tb-direct` per-project list) is a separate later plan. Here `tb-run` only adds the `.git` check, then runs the command as today.
  - **Small scope.** One CI workflow (gitleaks, shellcheck, `docker compose config`, toolbox build, a push to GHCR on `main`). One-page README. No docs folder, no hadolint, no release tags.
- **How you work:**
  - You cannot reach the host, run the real stack or create GitHub repos. The owner creates the repo and deploys.
  - Run docker, shellcheck and similar tools through `tb` (e.g. `tb docker run --rm -v "$PWD:$PWD" -w "$PWD" koalaman/shellcheck:stable ...`). The toolbox sees `/home/openchamber/workspaces` at the same path.
  - Run git and gh in OpenChamber, never through `tb`.
  - Mark a "Done when" that needs a deployed stack with "(after deploy)". List it in the PR description as an owner checklist, and leave it unchecked.

## Steps
Each step is one commit. Commit steps 2–7 locally and push once, in step 8.

- [x] 1. Clone the repository and create the branch
  Files: `/home/openchamber/workspaces/agent-stack/`.
  Change:
  - Run `gh repo view agent-stack --json url,owner,visibility`. If the repo doesn't exist, stop and ask the owner to run `gh repo create agent-stack --public --license agpl-3.0` and protect `main`. Don't create it yourself.
  - Clone it into `/home/openchamber/workspaces/agent-stack`. It should contain only `LICENSE` (AGPL-3.0).
  - Run `git switch -c agent/agent-stack-init`.
  Done when: `git status` is clean on `agent/agent-stack-init`, and `LICENSE` is AGPL-3.0.

- [x] 2. Import the toolbox source and make it generic
  Files: new `toolbox/Dockerfile`, `toolbox/entrypoint.sh`, `toolbox/sshd.conf`, `toolbox/reset.sh`, copied from `/home/openchamber/workspaces/agent-toolbox/`. New `client/tb`, copied from `/home/openchamber/.local/bin/tb`.
  Change:
  - Copy the files. Don't copy `compose.snippet.yaml`; step 3 replaces it.
  - Don't copy `crontab.txt` or the old `README.md`. Fold any host cron line they hold (the nightly `reset.sh`) into the README in step 7, without `/opt/agent-stack` paths.
  - In `toolbox/Dockerfile`, change the comment "Keep RUST_VERSION equal to RUST_VERSION in tetera/.github/workflows/ci.yml" to "Set RUST_VERSION to the Rust version your CI uses". Remove any other project-specific text.
  - In `toolbox/reset.sh`, replace any `/opt/agent-stack` path with something that works inside the container, or a documented variable.
  - Make sure every script is executable.
  Done when:
  - `grep -rniE 'tetera|/opt/agent-stack|commandcode|context7|exa_api' .` returns nothing.
  - shellcheck passes on `toolbox/*.sh` and `client/tb`.

- [x] 3. Write `compose.yaml` and `.env.example`
  Files: new `compose.yaml`, `.env.example`, `.gitignore` (ignore `.env`).
  Change:
  - Start from the host compose file in Context and apply these changes:
    - Write every bind mount in long syntax: `type: bind`, `source: ...`, `target: ...`, `bind: { create_host_path: false }`, plus `read_only: true` where it was `:ro`.
    - Data sources become `${STACK_DATA:-/opt/agent-stack}/openchamber/{local,cache,ssh,workspaces}`, `.../toolbox/authorized_keys` and `.../toolbox/hostkeys`.
    - Config sources follow the `${AGENT_CONFIG_DIR}` list in Context. Write the default inline as `${AGENT_CONFIG_DIR:-${STACK_DATA:-/opt/agent-stack}/config}`; check that Compose resolves the nested default with `docker compose config`.
    - **openchamber:** keep only `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY` in `environment`, and add `env_file: [{ path: <AGENT_CONFIG_DIR>/secrets.env, required: false }]`. Add the plans mount. Set ports to `127.0.0.1:${OPENCHAMBER_PORT:-3001}:3000`.
    - **litellm:** set `command: ["--config", "/app/config/config.yaml", "--port", "4000"]` and mount the litellm folder read-only. Keep `LITELLM_MASTER_KEY` and `CPA_API_KEY` in `environment`, and add the same optional `env_file`.
    - **cli-proxy-api:** keep both loopback ports, as variables with today's defaults (`CPA_PORT`, `CPA_OAUTH_PORT`). The loopback binding is a security rule; keep its comment.
    - **toolbox:**
      - Set `image: ${TOOLBOX_IMAGE:-ghcr.io/<owner>/agent-stack-toolbox:latest}` and keep `build: ./toolbox`.
      - Remove the tetera `.git` mount and add the worktree mount.
      - Set `mem_limit: ${TOOLBOX_MEM_LIMIT:-12g}` and keep `cpu_shares: 256` and `pids_limit: 8192`.
      - Keep the comment about the `toolbox` network.
    - Keep the named volumes `toolbox-home` and `toolbox-docker`, `restart: unless-stopped`, and `TZ: ${TZ:-UTC}` on every service.
  - `.env.example` lists every variable with a one-line comment: `STACK_DATA`, `AGENT_CONFIG_DIR`, `TOOLBOX_IMAGE`, `TOOLBOX_MEM_LIMIT`, `OPENCHAMBER_PORT`, `CPA_PORT`, `CPA_OAUTH_PORT`, `TZ`, plus the three keys with empty values. Add a comment saying deployers should store the keys as secrets.
  Done when:
  - `tb docker compose --env-file .env.example config -q` exits 0.
  - `tb docker compose --env-file .env.example config` shows no `./openchamber`, `./litellm` or `./cliproxyapi` sources, and every bind has `create_host_path: false`.
  - (after deploy) `docker compose up -d` with a missing `${AGENT_CONFIG_DIR}/plans` fails with "bind source path does not exist".
  Risk: Compose must be 2.24 or newer for `env_file.required`. State that in the README.

- [x] 4. Add the examples
  Files: new `examples/litellm/config.yaml`, `examples/cliproxyapi/config.yaml`, `examples/secrets.env.example`.
  Change:
  - **LiteLLM config:** a minimal `config.yaml` with one model routed through cli-proxy-api (`api_base: http://cli-proxy-api:8317/v1`, `api_key: os.environ/CPA_API_KEY`) and `general_settings.master_key: os.environ/LITELLM_MASTER_KEY`. Check the keys against current LiteLLM docs (Context7).
  - **cli-proxy-api config:** a minimal `config.yaml` with port 8317 and an `api-keys` entry the owner fills with the value of `CPA_API_KEY`. Check the format in the cli-proxy-api repository (`router-for-me/CLIProxyAPI`) docs or `config.example.yaml`.
  - **`secrets.env.example`:** commented examples such as `# OPENAI_API_KEY=`, `# GH_TOKEN=` and `# <MCP>_API_KEY=`. Explain that any variable here reaches `openchamber` and `litellm`.
  Done when: the files exist, contain no real values, and gitleaks (step 6) passes on them.

- [x] 5. Make `.git` read-only inside the toolbox
  Files: `toolbox/entrypoint.sh`, new `toolbox/tb-run`, new `toolbox/test-tb-run.sh`, `toolbox/Dockerfile` (COPY `tb-run` to `/usr/local/bin/tb-run`), `client/tb`.
  Change:
  - **`entrypoint.sh`:** before starting sshd, start a background root loop. Every 30 s it does:
    ```sh
    find /home/openchamber/workspaces -maxdepth 3 -name .git -prune -print
    find /home/openchamber/.local/share/opencode/worktree -maxdepth 4 -name .git -prune -print
    ```
    For each path where `[ -w "$p" ]` is true, it runs `mount --bind "$p" "$p" && mount -o remount,bind,ro "$p"`, and logs failures to `/var/log/tb-protect-git.log`. `-w` is false on a read-only mount, even for root, so already-protected paths are skipped. Skip a missing worktree directory quietly.
  - **`tb-run <cwd> -- <cmd...>`** runs as the `openchamber` user:
    1. `cd <cwd>` (fail if it doesn't exist).
    2. Find the nearest `.git` walking up from cwd, stopping at `/home/openchamber/workspaces` or the worktree root. It can be a directory or a file.
    3. If there is one and it is writable, re-check every 5 s for up to 60 s. If it is still writable, print `tb: <path> is writable; refusing to run (read-only .git protection not active, see /var/log/tb-protect-git.log)` to stderr and exit 77.
    4. Otherwise `exec "$@"`.

    Put the `.git` lookup in a function. `test-tb-run.sh` sources it and asserts on temp dirs: a `.git` directory, a `.git` file, a cwd nested under the repo, and no `.git` at all. Let a `TB_RUN_WAIT` variable shorten the wait for that test only.
  - **`client/tb`:** replace the remote `cd <PWD> && exec <cmd>` with `tb-run "$(printf %q "$PWD")" -- <quoted args>`. Keep the existing quoting, `-tt` and `stty` handling.
  Done when:
  - `tb bash toolbox/test-tb-run.sh` passes.
  - shellcheck passes.
  - (after deploy) `tb touch .git/hooks/x` fails with "Read-only file system" in any repo and in an OpenCode worktree.
  - (after deploy) the same `touch` from OpenChamber, without `tb`, succeeds; delete the file afterwards.
  - (after deploy) in a freshly cloned repo, the first `tb true` succeeds within 60 s.
  Risk: the remount may not be allowed under sysbox on the host's kernel. Then every `tb` command exits 77. The README must name the log file, and the owner reports back before any merge. Don't replace `/home/openchamber/.local/bin/tb` yourself: the running toolbox has no `tb-run` yet. The owner installs `client/tb` after deploying.

- [x] 6. Add CI
  Files: new `.github/workflows/ci.yml`.
  Change: one workflow, on `pull_request` and on `push` to `main`, `permissions: { contents: read, packages: write }`. Steps:
  1. Checkout with `fetch-depth: 0`.
  2. `gitleaks/gitleaks-action@v2`.
  3. `shellcheck toolbox/*.sh toolbox/tb-run client/tb` (preinstalled on ubuntu-latest).
  4. `bash toolbox/test-tb-run.sh`.
  5. `cp .env.example .env && docker compose config -q`.
  6. `docker/metadata-action` with image `ghcr.io/${{ github.repository_owner }}/agent-stack-toolbox` and tags `type=raw,value=latest,enable={{is_default_branch}}` and `type=sha`.
  7. `docker/login-action` to GHCR with `GITHUB_TOKEN`, only on `main`.
  8. `docker/build-push-action` with `context: toolbox` and `push: ${{ github.event_name == 'push' }}`, using the GHA build cache.

  Pin every action to a major version.
  Done when: CI on the PR (step 8) is green. It must not push on a PR.

- [x] 7. Write the README
  Files: new `README.md`.
  Change: one page, with these sections:
  - **What it is:** the four services and a short diagram.
  - **Security model:**
    - no credentials in the toolbox;
    - sysbox;
    - the toolbox network has no route to the providers;
    - read-only `.git` in the toolbox;
    - loopback-only ports, with remote access through your own VPN or tunnel;
    - `${AGENT_CONFIG_DIR}` holds secrets (OpenChamber auth files and `secrets.env`). Include an example `.gitignore` for anyone who versions that folder.
  - **Prerequisites:** Docker with Compose 2.24 or newer, and the sysbox runtime.
  - **Setup:**
    - Create the folders: `install -d -o 1000 -g 1000 $STACK_DATA/openchamber/{local,cache,ssh,workspaces} $AGENT_CONFIG_DIR/{openchamber,plans}`, plus the litellm and cliproxyapi folders.
    - Copy the examples.
    - Generate the toolbox SSH key pair (`$STACK_DATA/openchamber/ssh` ↔ `$STACK_DATA/toolbox/authorized_keys`) and create `hostkeys/`.
    - Copy `.env.example` to `.env`.
    - Run `docker compose up -d`.
    - Install `client/tb` as `~/.local/bin/tb` in OpenChamber.
  - **The GHCR image:** first-time pushes to GHCR are private, so make the package public, or set `TOOLBOX_IMAGE`.
  - **Using a Git-based deployer (e.g. Dockhand):** use absolute `${STACK_DATA}` paths, store the keys as secrets, and note that the named volumes are prefixed with the stack/project name.
  - **Migrating from a `./`-relative layout:**
    - `./openchamber/config` → `$AGENT_CONFIG_DIR/openchamber`
    - `./litellm/*` → `$AGENT_CONFIG_DIR/litellm/`
    - `./cliproxyapi/*` → `$AGENT_CONFIG_DIR/cliproxyapi/`
    - optional keys → `$AGENT_CONFIG_DIR/secrets.env`
    - plans: `docker compose cp openchamber:/home/openchamber/.opencode/plan $AGENT_CONFIG_DIR/plans` **before** the first redeploy.
  - **How `tb` works:** the read-only `.git` and exit code 77, and the nightly `reset.sh` cron line.
  Done when: every variable in `.env.example` is explained in the README, and `grep -niE 'tetera|/opt/agent-stack' README.md` matches only the `STACK_DATA` default.

- [x] 8. Push and open a draft PR
  Change:
  - Run gitleaks locally first: `tb docker run --rm -v "$PWD:$PWD" -w "$PWD" zricethezav/gitleaks:latest detect -s . --no-banner`.
  - `git push -u origin agent/agent-stack-init`.
  - `gh pr create --base main --draft --fill`.
  - Then edit the description to add an **owner deploy checklist** of every "(after deploy)" item from steps 3 and 5, plus these checks:
    - LiteLLM loads `custom_hooks.py` from `/app/config` (watch the startup log). If it doesn't, add a single-file mount at `/app/custom_hooks.py` instead.
    - Volumes keep their data when the deployer's project name differs from the old one (`docker volume ls | grep toolbox-`). If they don't, copy them or accept losing the caches.
    - `tb cat /sys/fs/cgroup/memory.max` prints `12884901888`.
    - From an OpenCode worktree, `tb pwd` prints that path.
    - The GHCR package is public, or `TOOLBOX_IMAGE` is set.
  Done when: CI is green on the PR and the description holds the checklist. Never merge.

## Out of scope
- Creating the GitHub repo, changing its settings or visibility, making the GHCR package public, or merging. The owner does these.
- Touching the host: `/opt/agent-stack`, Dockhand, cron, deploying or restarting containers.
- Replacing `/home/openchamber/.local/bin/tb` or editing `/home/openchamber/workspaces/agent-toolbox/`.
- The toolbox redesign: per-session containers, slots and queue, run limits, reaper, the `.tb-direct` per-project list, the cargo-deny install, and changes to `sshd.conf` build settings. A later plan covers these.
- A private config repo, versioning `${AGENT_CONFIG_DIR}`, or any secret in git, plain or encrypted.
- Webhooks, release tags, hadolint, a docs folder, a fixed compose `name:`, or making cli-proxy-api optional.
- Giving the toolbox credentials, the host Docker socket, or a route to the `default` network.
- Force-pushing or committing to `main`.
