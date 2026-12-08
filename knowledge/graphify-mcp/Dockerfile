FROM python:3.13.18-slim

RUN set -eu; \
    pip install --no-cache-dir "graphifyy[mcp]==0.9.128"; \
    useradd -u 10001 -m graphify

USER graphify
ENV HOME=/home/graphify
