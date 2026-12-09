# Knowledge stack

How `knowledge/` is put together: the services, how they talk, and why they are
exposed the way they are. The agent stack is in [agent-stack.md](agent-stack.md).

## Overview

Only the four web UIs are on the tailnet, through `tailscale serve` on the
host. The MCP servers and Anytype publish no port; agents reach them over the
shared, internal `knowledge-agents` network.

<!-- diagram:overview -->
```mermaid
flowchart LR
  browser["Browser"] --> tailnet["Tailscale"]
  tailnet --> host["tailscale serve (host)"]
  host --> port_8380["127.0.0.1:8380"]
  host --> port_8381["127.0.0.1:8381"]
  host --> port_8382["127.0.0.1:8382"]
  host --> port_8383["127.0.0.1:8383"]
  port_8380 --> svc_graphify-viewer
  port_8381 --> svc_codecharta
  port_8382 --> svc_openobserve
  port_8383 --> svc_sourcebot
  agents["Agents (openchamber)"] --> net_knowledge-agents
  net_knowledge-agents --> svc_anytype
  net_knowledge-agents --> svc_graphify-mcp
  net_knowledge-agents --> svc_code-review-graph-mcp
  nightly["Dagu nightly job"] --> site[".knowledge-site"]
  site --> svc_graphify-viewer
  site --> svc_graphify-mcp
  site --> svc_code-review-graph-mcp
  dind["docker (dind, agent stack)"] --> net_knowledge-telemetry
  net_knowledge-telemetry --> svc_openobserve
```
<!-- /diagram:overview -->

## Services (generated)

Generated from `knowledge/compose.yaml` by `scripts/gen-service-map.sh`. Do not
edit by hand; the hand-written table below adds purpose and data paths.

<!-- generated:services -->
```mermaid
flowchart LR
  svc_anytype["anytype<br/>knowledge-anytype:0.5.4"]
  svc_code-review-graph-mcp["code-review-graph-mcp<br/>knowledge-code-review-graph:2.4.0"]
  svc_codecharta["codecharta<br/>codecharta/codecharta-visualization:2.11.0"]
  svc_graphify-mcp["graphify-mcp<br/>knowledge-graphify-mcp:0.9.128"]
  svc_graphify-viewer["graphify-viewer<br/>caddy:2.11.9-alpine"]
  svc_openobserve["openobserve<br/>openobserve/openobserve:v1.2.0"]
  svc_postgres["postgres<br/>postgres:16.11-alpine"]
  svc_redis["redis<br/>redis:8.4-alpine"]
  svc_sourcebot["sourcebot<br/>ghcr.io/sourcebot-dev/sourcebot:v6.1.4"]
  net_default["default"]
  net_knowledge-agents["knowledge-agents"]
  net_knowledge-telemetry["knowledge-telemetry"]
  port_8380["127.0.0.1:8380"]
  port_8381["127.0.0.1:8381"]
  port_8382["127.0.0.1:8382"]
  port_8383["127.0.0.1:8383"]
  svc_anytype --> net_default
  svc_anytype --> net_knowledge-agents
  svc_code-review-graph-mcp --> net_knowledge-agents
  svc_codecharta --> net_default
  svc_graphify-mcp --> net_knowledge-agents
  svc_graphify-viewer --> net_default
  svc_openobserve --> net_default
  svc_openobserve --> net_knowledge-telemetry
  svc_postgres --> net_default
  svc_redis --> net_default
  svc_sourcebot --> net_default
  svc_codecharta --> port_8381
  svc_graphify-viewer --> port_8380
  svc_openobserve --> port_8382
  svc_sourcebot --> port_8383
```
<!-- /generated:services -->

## Services

| Service | Purpose | Image | Ports | Data path | Used by |
|---|---|---|---|---|---|
| `graphify-viewer` | Caddy file server for the generated code maps and mind maps | `caddy:2.11.9-alpine` | `127.0.0.1:8380 -> 8080` | `$WORKSPACES_DIR/.knowledge-site` (read-only) | user |
| `codecharta` | CodeCharta city visualization of the code metrics | `codecharta/codecharta-visualization:2.11.0` | `127.0.0.1:8381 -> 80` | none (reads uploaded files in the browser) | user |
| `openobserve` | Logs, metrics and traces from the dind daemon | `openobserve/openobserve:v1.2.0` | `127.0.0.1:8382 -> 5080` | `$STACK_DATA/openobserve` | user |
| `sourcebot` | Code search over the workspaces | `ghcr.io/sourcebot-dev/sourcebot:v6.1.4` | `127.0.0.1:8383 -> 3000` | `$STACK_DATA/sourcebot`, `$WORKSPACES_DIR` (read-only) | user |
| `postgres` | Sourcebot's database | `postgres:16.11-alpine` | none | `$STACK_DATA/sourcebot-postgres` | user (via sourcebot) |
| `redis` | Sourcebot's cache | `redis:8.4-alpine` | none | `$STACK_DATA/sourcebot-redis` | user (via sourcebot) |
| `anytype` | Headless Anytype API for notes | `knowledge-anytype:0.5.4` | none | `$STACK_DATA/anytype` | agents |
| `graphify-mcp` | Graphify MCP server, read-only over the merged graph | `knowledge-graphify-mcp:0.9.128` | none | `$WORKSPACES_DIR/.knowledge-site/graphify` (read-only) | agents |
| `code-review-graph-mcp` | code-review-graph MCP server, one `serve --http` per repo | `knowledge-code-review-graph:2.4.0` | none | `$WORKSPACES_DIR` (read-only), `$WORKSPACES_DIR/.knowledge-site/crg-data` (read-only) | agents |

## Data flows

- **User to web UI.** The browser reaches the tailnet, `tailscale serve` on the
  host terminates TLS and proxies to the loopback ports 8380-8383, and those
  reach `graphify-viewer`, `codecharta`, `openobserve` and `sourcebot`.
- **Agents to MCP.** openchamber joins `knowledge-agents` and reaches
  `graphify-mcp`, `code-review-graph-mcp` and `anytype`. No ports, no tiles.
- **Nightly graphs.** The Dagu `knowledge-site` job writes `.knowledge-site`;
  `graphify-viewer` serves it and the two MCP servers read the graphs from it.
- **Telemetry.** The agent stack's dind daemon sends container logs to
  `openobserve` over `knowledge-telemetry`.

## Design decisions

- **Web UI exposure is host `tailscale serve` plus loopback ports.** The user
  runs `tailscale serve` on the host; the containers publish
  `127.0.0.1:<port>` only.
- **Only web UIs on the tailnet.** graphify-mcp and code-review-graph-mcp are
  agents-only on `knowledge-agents` with no ports. Anytype is unchanged:
  internal, on `default` (its own cloud sync) and `knowledge-agents`.
- **Sourcebot lockdown removed.** sourcebot, postgres and redis sit on the
  default network, so sourcebot has internet egress (needed for its auth and
  indexing); postgres and redis publish no ports. `knowledge/sourcebot/config.json`
  is unchanged, and Sourcebot v6 removed `SOURCEBOT_TELEMETRY_DISABLED`, so no
  telemetry env var is set.
- **Graphify.** The cloud server is closed-source. The closest self-hosted
  equivalent is nightly per-repo graphs plus `graphify export wiki`,
  `graphify export callflow-html` and `graphify merge-graphs`, with
  `graphify-mcp` over HTTP for agents; `graphifyy` is pinned to 0.9.128.
- **code-review-graph.** `code-review-graph==2.4.0` (MIT) gives a D3
  `graph.html` per repo and an MCP server over HTTP. Its DB defaults inside the
  repo, but the repos are read-only, so `CRG_DATA_DIR` is always set.
  `serve --multi-repo` cannot be combined with `CRG_DATA_DIR`, so the entrypoint
  runs one `serve --http` per repo on consecutive ports. It has no auth option;
  that is safe only because it publishes no port.
- **Rejected: CodeGraph.** No web UI, stdio-only MCP, no Docker image.
- **Rejected: Tailscale sidecars.** A sidecar per container adds a moving part
  and a second tailnet identity; host `tailscale serve` does the job.
- **Rejected: replacing Graphify with code-review-graph.** They answer
  different questions (code maps and wiki vs. review graphs) and both are
  small.
- **Rejected: exposing MCP on the tailnet.** The MCP servers have no auth;
  they stay on the internal network, reachable only from the agent stack.
- **Docs diagrams.** The generated maps are guarded by
  `git diff --exit-code docs/`; the hand-drawn overviews are guarded by a name
  check. Only `docker compose` and `jq` are needed to regenerate.
