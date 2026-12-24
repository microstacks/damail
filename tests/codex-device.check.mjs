import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';

const base = 'http://damail.microstacks.local';
const request = (path, opts = {}) => fetch(base + path, { ...opts, signal: AbortSignal.timeout(15_000) });
const auth = '/api/admin/chatgpt-plan';
let ready = false;
for (let i = 0; i < 60; ++i) {
  if (await request('/healthz').then((r) => r.ok, () => false)) { ready = true; break; }
  await delay(1000);
}
assert.ok(ready, 'DaMail must be ready');
assert.equal((await request('/')).status, 200);
assert.equal((await request(auth + '/status')).status, 401);
const setup = await request('/api/auth/setup', {
  method: 'POST', headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ username: 'preview-owner', password: randomBytes(24).toString('hex'), locale: 'en' }),
});
assert.equal(setup.status, 200, await setup.clone().text());
const headers = {
  Cookie: setup.headers.get('set-cookie').split(';')[0],
  Origin: base,
  'Content-Type': 'application/json',
  'X-DaMail': '1',
};
const get = async (path) => {
  const r = await request(path, { headers });
  assert.ok(r.ok, await r.clone().text());
  return r.json();
};
assert.equal((await get(auth + '/status')).device, true);
assert.equal((await request(auth + '/start', { method: 'POST', headers: { ...headers, Origin: 'http://wrong.invalid' }, body: '{}' })).status, 403);
const start = async () => {
  const r = await request(auth + '/start', { method: 'POST', headers, body: '{}' });
  assert.ok(r.ok, await r.clone().text());
  const attempt = await r.json();
  assert.equal(attempt.verificationUrl, 'https://auth.openai.com/codex/device');
  assert.equal(attempt.userCode, 'TEST-CODE');
  assert.equal(attempt.url, undefined);
};
await start();
assert.equal((await get(auth + '/status')).loginState, 'pending');
assert.equal((await request(auth + '/pending', { method: 'DELETE', headers })).status, 200);
await start();
let status;
for (let i = 0; i < 6; i++) {
  status = await get(auth + '/status');
  if (status.connected) break;
}
assert.equal(status.connected, true);
assert.equal(status.email, 'preview@example.org');
const catalog = await get('/api/admin/assistant/models');
assert.equal(catalog.default.channelId, 'chatgpt-plan');
assert.deepEqual(catalog.channels.find((c) => c.id === 'chatgpt-plan').models, ['test-codex']);
const chat = await request('/api/admin/assistant/chat', {
  method: 'POST', headers,
  body: JSON.stringify({ content: 'Say hello.', channelId: 'chatgpt-plan' }),
});
assert.equal(chat.status, 200, await chat.clone().text());
const events = await chat.text();
assert.match(events, /DaMail via Codex\./);
assert.match(events, /"type":"tool_done"/);
assert.doesNotMatch(events, /"type":"error"/);
const id = JSON.parse(events.split('\n').find((line) => line.startsWith('data: ') && line.includes('"type":"conversation"')).slice(6)).id;
const saved = await get('/api/admin/assistant/conversations/' + id);
assert.equal(saved.messages.at(-1).content, 'DaMail via Codex.');
assert.equal((await request(auth + '/session', { method: 'DELETE', headers })).status, 200);
assert.equal((await get(auth + '/status')).connected, false);
console.log('DaMail .local: isolated device login, cancel, model listing, tool call, streamed chat, saved reply, and disconnect passed.');
