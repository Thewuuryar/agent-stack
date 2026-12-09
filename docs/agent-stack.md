# Agent stack

How `agent/` is put together: the services, how they talk, and why they are
split that way. The knowledge stack is in [knowledge-stack.md](knowledge-stack.md).

## Overview

Ports are host loopback only. The browser reaches `openchamber` directly or
through a tunnel; agents reach the knowledge stack's MCP servers over the
shared `knowledge-agents` network.

<!-- diagram:overview -->
```mermaid
flowchart LR
  browser["Browser"] --> port_3001["127.0.0.1:3001"]
  port_3001 --> svc_openchamber
  svc_openchamber --> svc_litellm
  svc_litellm --> svc_cli-proxy-api
  svc_cli-proxy-api --> models["Model providers"]
  svc_openchamber --> net_docker-api
  svc_dagu --> net_docker-api
  net_docker-api -->|"TLS 2376"| svc_docker
  svc_openchamber --> net_knowledge-agents
  svc_docker --> net_knowledge-telemetry
  browser --> port_8090["127.0.0.1:8090"]
  port_8090 --> svc_dagu
```
<!-- /diagram:overview -->

## Services (generated)

Generated from `agent/compose.yaml` (with `--profile automation`) by
`scripts/gen-service-map.sh`. Do not edit by hand; the hand-written table
below adds purpose and data paths.

<!-- generated:services -->
```mermaid
flowchart LR
  svc_cli-proxy-api["cli-proxy-api<br/>eceasy/cli-proxy-api:latest"]
  svc_dagu["dagu<br/>ghcr.io/dagucloud/dagu:2.28.1"]
  svc_docker["docker<br/>docker:29-dind"]
  svc_litellm["litellm<br/>ghcr.io/berriai/litellm:1.111.1"]
  svc_openchamber["openchamber<br/>ghcr.io/openchamber/openchamber:latest"]
  net_default["default"]
  net_docker-api["docker-api"]
  net_knowledge-agents["knowledge-agents (internal)"]
  net_knowledge-telemetry["knowledge-telemetry (internal)"]
  port_3001["127.0.0.1:3001"]
  port_54545["127.0.0.1:54545"]
  port_8090["127.0.0.1:8090"]
  port_8317["127.0.0.1:8317"]
  svc_cli-proxy-api --> net_default
  svc_dagu --> net_docker-api
  svc_docker --> net_docker-api
  svc_docker --> net_knowledge-telemetry
  svc_litellm --> net_default
  svc_openchamber --> net_default
  svc_openchamber --> net_docker-api
  svc_openchamber --> net_knowledge-agents
  svc_cli-proxy-api --> port_54545
  svc_cli-proxy-api --> port_8317
  svc_dagu --> port_8090
  svc_openchamber --> port_3001
```
<!-- /generated:services -->

## Services

| Service | Purpose | Image | Ports | Data path | Used by |
|---|---|---|---|---|---|
| `openchamber` | Agent UI and OpenCode workspaces; holds the dind client certs | `ghcr.io/openchamber/openchamber:latest` | `127.0.0.1:3001 -> 3000` | `$AGENT_CONFIG_DIR/openchamber`, `$AGENT_CONFIG_DIR/plans`, `$STACK_DATA/openchamber` (`local`, `cache`, `ssh`), `$WORKSPACES_DIR` | user, agents |
| `cli-proxy-api` | Model provider ("cpa") behind litellm; provider logins and OAuth callbacks | `eceasy/cli-proxy-api:latest` | `127.0.0.1:8317 -> 8317` (API and panel), `127.0.0.1:54545 -> 54545` (OAuth callback) | `$AGENT_CONFIG_DIR/cliproxyapi` (`config.yaml`, `auths`) | user (panel), agents (through litellm) |
| `litellm` | Model gateway: goat models first, cpa as fallback | `ghcr.io/berriai/litellm:1.111.1` | none (network only) | `$AGENT_CONFIG_DIR/litellm/config.yaml` | agents |
| `docker` | Docker-in-Docker on Sysbox for throwaway build containers; API on TLS 2376 | `docker:29-dind` | none | `$STACK_DATA/docker`, `$STACK_DATA/docker-certs/client`, `$WORKSPACES_DIR` | agents (`tb`) |
| `dagu` | Scheduled deterministic jobs (`knowledge-site`); profile `automation`; holds the dind client certs | `ghcr.io/dagucloud/dagu:2.28.1` | `127.0.0.1:8090 -> 8080` | `$STACK_DATA/dagu`, `./dagu` (DAG files, read-only) | user (UI), agents (jobs) |

## Data flows

- **User to model.** The browser opens `openchamber` on `127.0.0.1:3001`.
  openchamber sends model requests to `litellm`, which tries the goat models
  first and falls back to `cpa` (`cli-proxy-api`), which reaches the provider
  APIs and the OAuth endpoints.
- **Builds.** openchamber and dagu talk to the Docker API on `docker-api` over
  TLS 2376; `tb` starts throwaway containers on the nested daemon.
- **MCP.** openchamber joins `knowledge-agents` to reach the knowledge stack's
  MCP servers (graphify-mcp, code-review-graph-mcp) and Anytype. That network
  is internal: no internet egress.
- **Telemetry.** The dind daemon writes container logs to OpenObserve over
  `knowledge-telemetry`.

## Design decisions

- **Four services, one job each.** The UI, model provider, gateway and build
  daemon update and restart separately.
- **litellm tries goat first, then cpa.** The fallback routing is configured in
  openchamber; litellm only holds the model list and the cpa upstream key.
- **Throwaway build containers on a nested daemon.** Builds run in
  `docker run --rm` containers on a daemon inside a Sysbox container; the
  `docker` service is not privileged.
- **TLS on 2376 only, never 2375.** The plain API could be used to remount
  `.git` writable inside openchamber. The client certs are read-only and
  mounted into openchamber only.
- **`.git` read-only in `tb`.** It stops build scripts from rewriting hooks. It
  does not stop the agent, which holds the certs.
- **Docker API on its own network.** Only openchamber and dagu join
  `docker-api`, so nothing else can reach the daemon.
- **Two folders, no override file.** The agent stack owns the `knowledge-*`
  networks with fixed names; the knowledge stack joins them as `external`.
  A `compose.override.yaml` would be missing from a fresh clone.
- **Dagu holds the dind client certs.** It never joins `apps`, has no
  muximux tile, and runs deterministic jobs with no LLM steps.
- **Never on `apps`.** The agent services get no muximux tiles.
- **`create_host_path: false`.** A typo in a path fails at start instead of
  silently creating an empty folder.
- **Three keys in compose, the rest in `secrets.env`.**
  `OPENCHAMBER_UI_PASSWORD`, `LITELLM_MASTER_KEY` and `CPA_API_KEY` live in
  `.env`; provider keys go in the untracked `secrets.env`.
- **Ports on 127.0.0.1 only.** The host port is configurable, the loopback
  address is not.
- **gVisor later, not Kata.** Kata needs `/dev/kvm`, which a VPS usually lacks;
  the runtime stays `sysbox-runc` until then.
- **Out of scope:** per-session containers, queues, Coder, Dagger and
  per-project toolchains.
