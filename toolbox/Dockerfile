FROM ubuntu:24.04
# Set RUST_VERSION to the Rust version your CI uses.
ARG RUST_VERSION=1.97.0
ARG PLAYWRIGHT_VERSION=1.65.0
ARG EXTRA_APT=""
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg git jq python3 openssh-server tini \
      build-essential pkg-config \
      libwebkit2gtk-4.1-dev libayatana-appindicator3-dev librsvg2-dev libxdo-dev libssl-dev \
      $EXTRA_APT \
 && install -m 0755 -d /etc/apt/keyrings \
 && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
 && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" > /etc/apt/sources.list.d/nodesource.list \
 && curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc \
 && echo "deb [signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable" > /etc/apt/sources.list.d/docker.list \
 && apt-get update && apt-get install -y --no-install-recommends \
      nodejs docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
 && npx -y playwright@${PLAYWRIGHT_VERSION} install-deps chromium \
 && rm -rf /var/lib/apt/lists/* /root/.npm

RUN userdel -r ubuntu \
 && useradd -m -u 1000 -s /bin/bash -G docker openchamber \
 && mkdir -p /run/sshd /etc/ssh/authorized_keys /etc/ssh/hostkeys

COPY sshd.conf /etc/ssh/sshd_config.d/toolbox.conf
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY --chmod=0755 tb-run /usr/local/bin/tb-run
RUN chmod +x /usr/local/bin/entrypoint.sh

# rustup lives in the home volume (~/.rustup, ~/.cargo), installed as the user.
USER openchamber
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal \
      --default-toolchain ${RUST_VERSION} -c rustfmt -c clippy
USER root

ENTRYPOINT ["tini", "--", "entrypoint.sh"]
