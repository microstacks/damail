import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { randomBytes } from 'node:crypto';
import { createBroker } from './broker.mjs';

const origin = process.env.DAMAIL_GOOGLE_BROKER_URL;
const scope = 'openid email profile https://mail.google.com/';
let refreshed = 0;
const broker = createBroker({
  origin, key: randomBytes(32), googleClientId: 'inbox-web', googleClientSecret: 'inbox-test-secret',
  damailGoogle: { id: 'damail-web', secret: 'damail-test-secret' },
  async fetchGoogle(url, { body }) {
    assert.equal(url, 'https://oauth2.googleapis.com/token');
    assert.equal(body.get('client_id'), 'damail-web');
    assert.equal(body.get('client_secret'), 'damail-test-secret');
    if (body.get('grant_type') === 'authorization_code') {
      assert.equal(body.get('code'), 'fixture-code');
      assert.equal(body.get('redirect_uri'), origin + '/oauth/google/callback');
      return Response.json({ access_token: 'first-token', refresh_token: 'initial-google-refresh', expires_in: 1, scope });
    }
    assert.equal(body.get('grant_type'), 'refresh_token');
    assert.equal(body.get('refresh_token'), 'initial-google-refresh');
    refreshed++;
    return Response.json({ access_token: 'renewed-token', expires_in: 3600, scope });
  },
}).listen(0, '127.0.0.1');
await once(broker, 'listening');

const request = globalThis.fetch;
const fixtureAddr = 'http://127.0.0.1:' + broker.address().port;
globalThis.fetch = async (resource, options) => {
  const url = new URL(resource);
  if (url.origin === origin) return request(fixtureAddr + url.pathname, options);
  if (url.href === 'https://openidconnect.googleapis.com/v1/userinfo') {
    assert.equal(new Headers(options.headers).get('authorization'), 'Bearer first-token');
    return Response.json({ email: 'mailbox@example.invalid', email_verified: true, name: 'Test Mailbox' });
  }
  throw new Error('Unexpected outbound fetch in isolated Google broker test');
};

// Only the test harness can drive the simulated provider redirect and count refreshes.
createServer(async (req, res) => {
  const url = new URL(req.url, fixtureAddr);
  if (url.pathname === '/oauth/google/callback') {
    const result = await request(fixtureAddr + url.pathname + url.search);
    res.writeHead(result.status);
    return res.end(await result.text());
  }
  if (url.pathname === '/refresh-count') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify(refreshed));
  }
  res.writeHead(404).end();
}).listen(18080, '0.0.0.0');
