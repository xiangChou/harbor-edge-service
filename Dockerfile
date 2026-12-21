# syntax=docker/dockerfile:1
# Self-contained multi-stage build for a generic amd64 Linux container platform (>= 512MB RAM).
# Nothing needs to be downloaded or compiled by hand before building.

# ---- Stage 1: build the refresher ----
FROM golang:1.22-alpine AS refresh-build
WORKDIR /src
COPY refresh/go.mod ./
COPY refresh/ ./
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/refresh .

# ---- Stage 2: fetch official upstream binaries ----
FROM alpine:3.20 AS deps
RUN apk add --no-cache ca-certificates curl gzip tar
ARG MIHOMO_VERSION=v1.19.35
ARG CADDY_VERSION=2.11.9
RUN mkdir -p /out \
 && curl -fsSL -o /tmp/core.gz "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VERSION}/mihomo-linux-amd64-${MIHOMO_VERSION}.gz" \
 && gzip -dc /tmp/core.gz > /out/core \
 && curl -fsSL -o /tmp/edge.tgz "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/caddy_${CADDY_VERSION}_linux_amd64.tar.gz" \
 && tar -xzf /tmp/edge.tgz -C /out caddy \
 && mv /out/caddy /out/edge \
 && chmod +x /out/core /out/edge

# ---- Stage 3: runtime ----
FROM alpine:3.20
RUN apk add --no-cache ca-certificates python3
COPY --from=deps /out/core /usr/local/bin/core
COPY --from=deps /out/edge /usr/local/bin/edge
COPY --from=refresh-build /out/refresh /usr/local/bin/refresh
COPY rootfs/ /
COPY scripts/make_feed.py scripts/build_seeds.py /usr/local/bin/
RUN chmod +x /usr/local/bin/start.sh /usr/local/bin/core /usr/local/bin/edge /usr/local/bin/refresh \
 && mkdir -p /tmp/lists /tmp/feed /tmp/app
ENV PORT=10000
EXPOSE 10000
CMD ["/bin/sh", "/usr/local/bin/start.sh"]
