FROM python:3.13.18-slim

RUN set -eu; \
    pip install --no-cache-dir code-review-graph==2.4.0; \
    useradd -u 10001 -m graphify

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

USER graphify
ENV HOME=/home/graphify

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
