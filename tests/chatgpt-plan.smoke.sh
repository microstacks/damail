#!/usr/bin/env bash
set -euo pipefail

image=${1:-microstacks/damail:chatgpt-plan-test}
here=$(cd "$(dirname "$0")" && pwd)
prefix="damail-chatgpt-smoke-$$"
cleanup() {
  docker rm -fv "$prefix-app" "$prefix-db" >/dev/null 2>&1 || true
  docker network rm "$prefix" >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker network create "$prefix" >/dev/null
password=$(openssl rand -hex 24)
docker run -d --name "$prefix-db" --network "$prefix" \
  -e POSTGRES_USER=damail -e POSTGRES_DB=damail -e POSTGRES_PASSWORD="$password" \
  pgvector/pgvector@sha256:5b07d56d9dff59b4dcfa6bb385f1870c9c4a2f30389bab4444e8d361e0739061 >/dev/null
for retry in {1..60}; do
  if docker exec "$prefix-db" pg_isready -h 127.0.0.1 -U damail -d damail >/dev/null; then break; fi
  sleep 1
done
docker run -d --name "$prefix-app" --network "$prefix" -p 127.0.0.1::8787 \
  -v "$here/chatgpt-plan.mock.mjs:/app/provider.mock.mjs:ro" \
  -e DATABASE_URL="postgres://damail:$password@$prefix-db:5432/damail" \
  -e DAMAIL_GOOGLE_CLIENT_ID=google-default-client \
  -e PUBLIC_URL=http://127.0.0.1 -e UPDATE_CHECK=false -e DAMAIL_CHATGPT_PLAN=true \
  "$image" node --import /app/provider.mock.mjs dist/index.js >/dev/null

ADDR="http://$(docker port "$prefix-app" 8787/tcp)" node --input-type=module <<'JS'
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { setTimeout as sleep } from 'node:timers/promises';
const watchdog = setTimeout(() => { throw Error('Timed out waiting for DaMail'); }, 90_000);
const base = process.env.ADDR;
const root = '/api/admin/chatgpt-plan';
const assistant = '/api/admin/assistant';
const request = (path, opts = {}) => fetch(base + path, {
  redirect: 'manual', signal: AbortSignal.timeout(5000), ...opts,
});
let ready = false;
for (let attempt = 0; attempt < 60 && !ready; attempt++) {
  ready = await request('/healthz').then((r) => r.ok).catch(() => false);
  if (!ready) await sleep(1000);
}
assert(ready);
assert.equal((await request(root + '/status')).status, 401);
const setup = await request('/api/auth/setup', {
  method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ username: 'smoke', password: randomBytes(20).toString('hex'), locale: 'en' }),
});
assert.equal(setup.status, 200);
const cookie = setup.headers.get('set-cookie').split(';')[0];
const headers = { cookie, 'content-type': 'application/json', 'x-damail': '1' };
for (const code of ['default-client', 'without-secret', 'with-secret']) {
  const useDefault = code === 'default-client';
  const withSecret = code === 'with-secret';
  const clientId = useDefault ? 'google-default-client' : 'google-smoke-client';
  const payload = { clientId, ...(withSecret ? { clientSecret: 'test-only-client-secret' } : {}) };
  const config = await request('/api/admin/oauth/google', useDefault ? { headers } : {
    method: 'PUT', headers, body: JSON.stringify(payload),
  });
  assert.equal(config.status, 200);
  const settings = await config.json();
  assert.equal(settings.clientId, clientId);
  assert.equal(settings.hasSecret, withSecret);
  const launch = await request('/api/oauth/google/start', { headers });
  assert.equal(launch.status, 302);
  const google = new URL(launch.headers.get('location'));
  assert.equal(google.origin, 'https://accounts.google.com');
  assert.equal(google.searchParams.get('client_id'), clientId);
  assert.equal(google.searchParams.get('redirect_uri'), 'http://127.0.0.1/api/oauth/google/callback');
  assert.equal(google.searchParams.get('code_challenge_method'), 'S256');
  const query = new URLSearchParams({ code, state: google.searchParams.get('state') });
  const callback = await request('/api/oauth/google/callback?' + query, { headers });
  assert.equal(callback.status, 302);
  assert.equal(new URL(callback.headers.get('location'), base).searchParams.get('oauth_error'), 'exchange_fixture_' + code);
}
const outlookConfig = await request('/api/admin/oauth/microsoft', {
  method: 'PUT', headers, body: JSON.stringify({ clientId: 'outlook-smoke-client', tenant: 'common' }),
});
assert.equal(outlookConfig.status, 200);
const outlookLaunch = await request('/api/oauth/microsoft/start', { headers });
assert.equal(outlookLaunch.status, 302);
const outlook = new URL(outlookLaunch.headers.get('location'));
assert.equal(outlook.origin, 'https://login.microsoftonline.com');
assert.equal(outlook.searchParams.get('redirect_uri'), 'http://127.0.0.1/api/oauth/microsoft/callback');
assert.equal(outlook.searchParams.get('code_challenge_method'), 'S256');
const start = async () => {
  const response = await request(root + '/start', { method: 'POST', headers, body: '{}' });
  assert.equal(response.status, 200);
  return new URL((await response.json()).url);
};
const callback = async (attempt, code, { state = attempt.searchParams.get('state'), issued = true } = {}) => {
  const params = new URLSearchParams({ code, state, ...(issued ? { client_id: 'oaiapp_smoke' } : {}) });
  const response = await request('/auth/chatgpt/callback?' + params, { headers: { cookie } });
  assert.equal(response.status, 303);
  return new URL(response.headers.get('location'), base).searchParams.get('chatgpt');
};
const first = await start();
assert.equal(first.origin, 'https://auth.openai.com');
assert.equal(first.searchParams.get('client_id'), 'dynamic_agent_client');
assert.equal(first.searchParams.get('redirect_uri'), 'http://127.0.0.1/auth/chatgpt/callback');
assert.equal(first.searchParams.get('code_challenge_method'), 'S256');
assert.equal(await callback(first, first.searchParams.get('nonce'), { state: 'invalid' }), 'expired');
assert.equal(await callback(first, 'no-consent.' + first.searchParams.get('nonce')), 'declined');
assert.equal((await (await request(root + '/status', { headers })).json()).connected, false);
const second = await start();
assert.equal(second.searchParams.get('ext_agent_host_id'), first.searchParams.get('ext_agent_host_id'));
assert.equal(await callback(second, 'bad-nonce.' + second.searchParams.get('nonce')), 'failed');
const verified = await start();
assert.equal(await callback(verified, verified.searchParams.get('nonce')), 'connected');
assert.equal(await callback(verified, verified.searchParams.get('nonce')), 'expired');
assert.deepEqual(await (await request(root + '/status', { headers })).json(), {
  enabled: true, connected: true, email: 'test@example.invalid',
});
const returning = await start();
assert.equal(returning.searchParams.get('client_id'), 'oaiapp_smoke');
assert.equal(await callback(returning, 'different.' + returning.searchParams.get('nonce'), { issued: false }), 'failed');
const models = await (await request(assistant + '/models', { headers })).json();
assert.equal(models.default.model, 'test-plan-model');
assert.equal(models.chatgptModelNames['test-plan-model'], 'Test model');
assert.deepEqual(models.channels.find((ch) => ch.id === 'chatgpt-plan').models, ['test-plan-model', 'alternate-plan-model']);
const chat = await request(assistant + '/chat', {
  method: 'POST', headers, body: JSON.stringify({ content: 'List my linked mailboxes.' }),
});
assert.equal(chat.status, 200);
const events = await chat.text();
assert.match(events, /"type":"tool_done".*"ok":true/);
assert.match(events, /ChatGPT plan test reply/);
assert.match(events, /"type":"done"/);
const history = await (await request(assistant + '/conversations/1', { headers })).json();
assert.equal(history.messages.at(-1).content, 'ChatGPT plan test reply');
const switched = await request(assistant + '/chat', {
  method: 'POST', headers,
  body: JSON.stringify({ conversationId: 1, content: 'Use the alternate model.', channelId: 'chatgpt-plan', model: 'alternate-plan-model' }),
});
assert.equal(switched.status, 200);
const switchedEvents = await switched.text();
assert.match(switchedEvents, /"type":"model","model":"alternate-plan-model"/);
assert.match(switchedEvents, /"type":"tool_done".*"ok":true/);
assert.match(switchedEvents, /Alternate model reply/);
assert.doesNotMatch(switchedEvents, /"type":"error"/);
const unavailable = await request(assistant + '/chat', {
  method: 'POST', headers,
  body: JSON.stringify({ conversationId: 1, content: 'Do not send', channelId: 'chatgpt-plan', model: 'hidden-model' }),
});
assert.equal(unavailable.status, 400);
const disconnect = await request(root + '/session', { method: 'DELETE', headers });
assert.deepEqual(await disconnect.json(), { revoked: true });
const denied = await request(assistant + '/chat', {
  method: 'POST', headers, body: JSON.stringify({ content: 'Do not send', channelId: 'chatgpt-plan' }),
});
assert.equal(denied.status, 409);
console.log('OAuth mock passed: default Gmail client, saved override, optional secret, and ChatGPT sign-in, model selection, tool streaming and disconnect.');
clearTimeout(watchdog);
JS
