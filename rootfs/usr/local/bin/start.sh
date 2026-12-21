#!/bin/sh
# Starts the three neutral-named components:
#   core    = primary engine (userspace outbound tunnels, local listeners)
#   edge    = HTTP front (path router + list feed + cover page)
#   refresh = periodic pool refresher with hot-reload
#
# Runtime environment (set in the platform dashboard, never committed):
#   APP_UUID       required. Substituted for <YOUR_UUID> in core.yaml.
#   FEED_TOKEN     required. Substituted for <YOUR_FEED_TOKEN> in edge.conf; feed is served at /feed-$FEED_TOKEN.
#   PORT           injected by the platform (Render default 10000); falls back to 8080.
#   APP_DOMAIN     optional. Public HTTPS hostname used in the generated list;
#                  defaults to RENDER_EXTERNAL_HOSTNAME.
set -u

RUN=/tmp/app
mkdir -p /tmp/lists /tmp/feed "$RUN"

PORT="${PORT:-8080}"
export PORT
DOMAIN="${APP_DOMAIN:-${RENDER_EXTERNAL_HOSTNAME:-}}"

if [ -z "${APP_UUID:-}" ]; then
  echo "start: APP_UUID is not set" >&2
  exit 1
fi
if [ -z "${FEED_TOKEN:-}" ]; then
  echo "start: FEED_TOKEN is not set" >&2
  exit 1
fi
case "$APP_UUID$FEED_TOKEN" in
  *[!A-Za-z0-9-]*) echo "start: APP_UUID / FEED_TOKEN may only contain letters, digits and '-'" >&2; exit 1 ;;
esac

for f in /etc/app/seeds/*.yaml; do
  [ -e "$f" ] || continue
  b=$(basename "$f")
  [ -f "/tmp/lists/$b" ] || cp "$f" "/tmp/lists/$b"
done

sed "s|<YOUR_UUID>|$APP_UUID|g" /etc/app/core.yaml > "$RUN/core.yaml"
sed -e "s|<YOUR_FEED_TOKEN>|$FEED_TOKEN|g" -e "s|<LISTEN_PORT>|$PORT|g" /etc/app/edge.conf > "$RUN/edge.conf"

COUNTRIES=$(grep -v '^[[:space:]]*$' /etc/app/seeds/countries.txt | tr -d '\r' | paste -sd, -)
if [ -n "$DOMAIN" ]; then
  python3 /usr/local/bin/make_feed.py --domain "$DOMAIN" --uuid "$APP_UUID" \
    --countries "$COUNTRIES" --out /tmp/feed/list.txt || echo "start: list generation failed" >&2
else
  echo "start: no APP_DOMAIN / RENDER_EXTERNAL_HOSTNAME; list feed left empty" >&2
  : > /tmp/feed/list.txt
fi

echo "start: listening on :$PORT, domain=${DOMAIN:-none}, countries=$COUNTRIES"

term() {
  kill "$CORE_PID" "$REFRESH_PID" 2>/dev/null
  [ -n "${EDGE_PID:-}" ] && kill "$EDGE_PID" 2>/dev/null
}
trap term TERM INT

GOMEMLIMIT=280MiB /usr/local/bin/core -d /tmp -f "$RUN/core.yaml" &
CORE_PID=$!
GOMEMLIMIT=48MiB /usr/local/bin/refresh &
REFRESH_PID=$!
GOMEMLIMIT=64MiB /usr/local/bin/edge run --config "$RUN/edge.conf" --adapter caddyfile &
EDGE_PID=$!

# If any component exits, stop the rest so the platform restarts the container.
while :; do
  for p in "$CORE_PID" "$REFRESH_PID" "$EDGE_PID"; do
    if ! kill -0 "$p" 2>/dev/null; then
      wait "$p"; rc=$?
      echo "start: component pid $p exited (rc=$rc), shutting down" >&2
      term
      exit "$rc"
    fi
  done
  sleep 5 &
  wait $!
done
