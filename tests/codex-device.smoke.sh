#!/bin/sh
set -eu
image=${1:?usage: sh tests/codex-device.smoke.sh IMAGE}
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
name=damail-codex-smoke-$$
password=$(openssl rand -hex 24)
d() { docker --context "${DAMAIL_DOCKER_CONTEXT:-desktop-linux}" "$@"; }
cleanup() {
  status=$?
  trap - EXIT
  if [ "$status" -ne 0 ]; then d logs --tail 40 "$name-app" >&2 || true; fi
  d rm -fv "$name-app" "$name-db" >/dev/null 2>&1 || true
  d network rm "$name" >/dev/null 2>&1 || true
  exit "$status"
}
d network create --internal "$name" >/dev/null
trap cleanup EXIT
d run -d --name "$name-db" --network "$name" -e POSTGRES_USER=damail -e POSTGRES_DB=damail \
  -e POSTGRES_PASSWORD="$password" pgvector/pgvector:pg17 >/dev/null
for i in $(seq 1 60); do
  if d exec "$name-db" pg_isready -h 127.0.0.1 -U damail -d damail >/dev/null; then break; fi
  sleep 1
done
d run -d --no-healthcheck --name "$name-app" --network "$name" --network-alias damail.microstacks.local \
  -e PORT=80 -e HOST=0.0.0.0 -e PUBLIC_URL=http://127.0.0.1 -e UPDATE_CHECK=false \
  -e DATABASE_URL="postgres://damail:$password@$name-db:5432/damail" \
  -e DAMAIL_CHATGPT_PLAN=true -e DAMAIL_BROWSER_ORIGIN=http://damail.microstacks.local \
  -e DAMAIL_CODEX_BINARY=/app/codex-device.mock.mjs \
  -v "$here/codex-device.mock.mjs:/app/codex-device.mock.mjs:ro" "$image" >/dev/null
d run --rm --network "$name" --entrypoint node \
  -v "$here/codex-device.check.mjs:/app/codex-device.check.mjs:ro" "$image" /app/codex-device.check.mjs
