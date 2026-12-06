FROM debian:bookworm-20251117-slim

ARG ANYTYPE_CLI_VERSION=v0.5.4
ARG ANYTYPE_CLI_SHA256=511b89f04a71c71ca0721d14eb6eabf96d389f101f1da69365201aa030580458

RUN set -eu; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl; \
    rm -rf /var/lib/apt/lists/*; \
    tmp=$(mktemp -d); \
    file="anytype-cli-${ANYTYPE_CLI_VERSION}-linux-amd64.tar.gz"; \
    curl -fsSL -o "$tmp/$file" "https://github.com/anyproto/anytype-cli/releases/download/${ANYTYPE_CLI_VERSION}/${file}"; \
    (cd "$tmp" && echo "${ANYTYPE_CLI_SHA256}  ${file}" | sha256sum -c -); \
    tar -tzf "$tmp/$file"; \
    mkdir "$tmp/x"; \
    tar -xzf "$tmp/$file" -C "$tmp/x"; \
    bin=$(find "$tmp/x" -type f -name anytype | head -n 1); \
    [ -n "$bin" ] || { echo "no file named anytype in $file" >&2; exit 1; }; \
    install -m 0755 "$bin" /usr/local/bin/anytype; \
    rm -rf "$tmp"; \
    useradd -u 1000 -m anytype

USER anytype
ENV HOME=/home/anytype
