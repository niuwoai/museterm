FROM node:24-bookworm-slim@sha256:57701ab7c5e907b8a28c043c4ae5dad66156fc2016bc05602f07d688cf2c0202
WORKDIR /app
RUN mkdir /config /state && chown node:node /config /state && chmod 700 /config /state
COPY museterm/AppVersion.swift museterm/
COPY tools/ops/creem/server.cjs tools/ops/creem/
USER node
ENV OPS_CONTAINER=1
HEALTHCHECK --interval=15s --timeout=4s --start-period=3s --retries=3 CMD ["node","-e","fetch('http://127.0.0.1:8787/healthz').then(r=>process.exit(r.ok?0:1))"]
CMD ["node","tools/ops/creem/server.cjs"]
