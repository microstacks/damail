#!/usr/bin/env bash
set -euo pipefail

image=${1:?Usage: bash tests/google-broker.smoke.sh DA_MAIL_IMAGE /path/to/oauth-broker/server.mjs}
broker=${2:?Provide the broker server.mjs from the DaMail-enabled broker checkout}
broker=$(cd "$(dirname "$broker")" && pwd)/$(basename "$broker")
here=$(cd "$(dirname "$0")" && pwd)
prefix="damail-broker-smoke-$$"
cleanup() {
  docker rm -fv "$prefix-app" "$prefix-db" >/dev/null 2>&1 || true
  docker network rm "$prefix" >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker network create --internal "$prefix" >/dev/null
password=$(openssl rand -hex 24)
docker run -d --name "$prefix-db" --network "$prefix" \
  -e POSTGRES_USER=damail -e POSTGRES_DB=damail -e POSTGRES_PASSWORD="$password" \
  pgvector/pgvector@sha256:5b07d56d9dff59b4dcfa6bb385f1870c9c4a2f30389bab4444e8d361e0739061 >/dev/null
for retry in {1..60}; do
  if docker exec "$prefix-db" pg_isready -h 127.0.0.1 -U damail -d damail >/dev/null; then break; fi
  sleep 1
done
docker run -d --name "$prefix-app" --network "$prefix" \
  -v "$here/google-broker.mock.mjs:/app/broker.mock.mjs:ro" -v "$broker:/app/broker.mjs:ro" \
  -e DATABASE_URL="postgres://damail:$password@$prefix-db:5432/damail" \
  -e DAMAIL_GOOGLE_BROKER_URL=https://broker.example.invalid -e SYNC_ENABLED=false -e UPDATE_CHECK=false \
  "$image" node --import /app/broker.mock.mjs dist/index.js >/dev/null

docker exec -i -e ADDR=http://127.0.0.1:8787 -e FIXTURE=http://127.0.0.1:18080 "$prefix-app" node --input-type=module <<'JS'
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { setTimeout as sleep } from 'node:timers/promises';

const watchdog = setTimeout(() => { throw new Error('DaMail broker smoke timed out'); }, 90_000);
const request = (path, opts = {}) => fetch(process.env.ADDR + path, {
  redirect: 'manual', signal: AbortSignal.timeout(5000), ...opts,
});
let ready = false;
for (let i = 0; i < 60 && !ready; i++) {
  ready = await request('/healthz').then((r) => r.ok).catch(() => false);
  if (!ready) await sleep(1000);
}
assert(ready);
const setup = await request('/api/auth/setup', {
  method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ username: 'smoke', password: randomBytes(20).toString('hex'), locale: 'en' }),
});
assert.equal(setup.status, 200);
const cookie = setup.headers.get('set-cookie').split(';')[0];
const headers = { cookie, 'content-type': 'application/json', 'x-damail': '1' };
const cfg = await (await request('/api/admin/oauth/google', { headers })).json();
assert.equal(cfg.brokerOrigin, 'https://broker.example.invalid');
assert.equal(cfg.clientId, '');
assert.equal(cfg.hasSecret, false);
const start = await request('/api/oauth/google/start', { headers });
assert.equal(start.status, 302);
const attempt = new URL(start.headers.get('location'), process.env.ADDR).searchParams.get('broker_attempt');
assert.match(attempt, /^[A-Za-z0-9_-]{43}$/);
const poll = (override = headers) => request('/api/oauth/google/broker', {
  method: 'POST', headers: override, body: JSON.stringify({ attempt }),
});
assert.equal((await poll({ 'content-type': 'application/json' })).status, 401);
assert.equal((await poll({ cookie, 'content-type': 'application/json' })).status, 403);
const pending = await poll();
assert.equal(pending.status, 200);
const target = new URL((await pending.json()).authorization);
assert.equal(target.origin, 'https://accounts.google.com');
assert.equal(target.searchParams.get('client_id'), 'damail-web');
assert.match(target.searchParams.get('scope'), /https:\/\/mail\.google\.com\//);
const callback = new URL('/oauth/google/callback', process.env.FIXTURE);
callback.search = new URLSearchParams({ code: 'fixture-code', state: target.searchParams.get('state') }).toString();
assert.equal((await fetch(callback)).status, 200);
const results = await Promise.all([poll(), poll()].map(async (r) => (await r).json()));
assert.deepEqual(results, [{ email: 'mailbox@example.invalid' }, { email: 'mailbox@example.invalid' }]);

const accounts = await (await request('/api/admin/accounts', { headers })).json();
assert.equal(accounts.length, 1);
assert.equal(accounts[0].email, 'mailbox@example.invalid');
assert.equal((await fetch(process.env.FIXTURE + '/refresh-count').then((r) => r.json())), 0);
const probe = await request('/api/admin/accounts/test', {
  method: 'POST', headers, body: JSON.stringify({ id: accounts[0].id }),
});
// The account probe refreshes the token before validating that IMAP fields are present.
assert.equal(probe.status, 400);
assert.match((await probe.json()).error, /Enter the server/);
assert.equal((await fetch(process.env.FIXTURE + '/refresh-count').then((r) => r.json())), 1);
console.log('DaMail broker test passed: consent, authenticated one-time redemption, mailbox linking, and refresh.');
clearTimeout(watchdog);
JS
