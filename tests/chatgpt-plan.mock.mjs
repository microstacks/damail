import assert from 'node:assert/strict';
import { generateKeyPairSync, sign } from 'node:crypto';

const issuer = 'https://auth.openai.com';
const origin = 'https://api.openai.com/v1';
const clientId = 'oaiapp_smoke';
const scope = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const kid = 'test-only';
const jwk = { ...publicKey.export({ format: 'jwk' }), kid, use: 'sig', alg: 'RS256' };
const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const token = (nonce, subject = 'test-subject') => {
  const iat = Math.floor(Date.now() / 1000);
  const input = encode({ alg: 'RS256', kid }) + '.' + encode({
    iss: issuer, aud: clientId, sub: subject, nonce, iat, exp: iat + 300, email: 'test@example.invalid',
  });
  return input + '.' + sign('RSA-SHA256', Buffer.from(input), privateKey).toString('base64url');
};

function stream(events) {
  return new Response(events.map((event) => 'data: ' + JSON.stringify(event) + '\n\n').join(''), {
    headers: { 'content-type': 'text/event-stream' },
  });
}

// Never forward a smoke test request to a real identity or inference provider.
globalThis.fetch = async (resource, options) => {
  const request = new Request(resource, options);
  if (request.url === 'https://oauth2.googleapis.com/token') {
    const input = new URLSearchParams(await request.text());
    assert.equal(input.get('grant_type'), 'authorization_code');
    assert.equal(input.get('redirect_uri'), process.env.PUBLIC_URL + '/api/oauth/google/callback');
    assert(input.get('code_verifier')?.length >= 43);
    const code = input.get('code');
    assert(['default-client', 'with-secret', 'without-secret'].includes(code));
    assert.equal(input.get('client_id'), code === 'default-client' ? 'google-default-client' : 'google-smoke-client');
    assert.equal(input.get('client_secret'), code === 'with-secret' ? 'test-only-client-secret' : null);
    // Stop at the exchange so the test never starts an IMAP connection.
    return Response.json({ error: 'exchange_fixture_' + code }, { status: 400 });
  }
  if (request.url === issuer + '/.well-known/jwks.json') return Response.json({ keys: [jwk] });
  if (request.url === issuer + '/api/accounts/oauth/token') {
    const input = new URLSearchParams(await request.text());
    assert.equal(input.get('client_id'), clientId);
    assert.equal(input.get('resource'), origin);
    assert.equal(input.has('client_secret'), false);
    if (input.get('grant_type') === 'authorization_code') {
      assert.equal(input.get('redirect_uri'), process.env.PUBLIC_URL + '/auth/chatgpt/callback');
      assert(input.get('code_verifier')?.length >= 43);
      const code = input.get('code');
      if (code.startsWith('different.')) {
        return Response.json({ id_token: token(code.split('.')[1], 'another-subject'), token_type: 'Bearer',
          access_token: 'never-use', refresh_token: 'never-use-refresh', scope, expires_in: 3600 });
      }
      if (code.startsWith('no-consent.')) return Response.json({ id_token: token(code.split('.')[1]), scope: 'openid' });
      if (code.startsWith('bad-nonce.')) return Response.json({ id_token: token('invalid-nonce') });
      return Response.json({ id_token: token(code), token_type: 'Bearer', access_token: 'initial',
        refresh_token: 'refresh-initial', scope, expires_in: 1 });
    }
    assert.equal(input.get('grant_type'), 'refresh_token');
    assert.equal(input.get('refresh_token'), 'refresh-initial');
    return Response.json({ token_type: 'Bearer', access_token: 'renewed', refresh_token: 'refresh-renewed', scope, expires_in: 3600 });
  }
  if (request.url === issuer + '/api/accounts/oauth/revoke') {
    const input = new URLSearchParams(await request.text());
    assert.equal(input.get('token'), 'refresh-renewed');
    return new Response(null);
  }
  if (request.url === origin + '/models') {
    assert.equal(request.headers.get('authorization'), 'Bearer renewed');
    return Response.json({ models: [
      { slug: 'test-plan-model', display_name: 'Test model', visibility: 'list' },
      { slug: 'alternate-plan-model', display_name: 'Alternate model', visibility: 'list' },
      { slug: 'hidden-model', visibility: 'hidden' },
    ] });
  }
  if (request.url === origin + '/responses') {
    assert.equal(request.headers.get('authorization'), 'Bearer renewed');
    const body = await request.json();
    const expectedModel = body.input.some((item) => item.role === 'user' && item.content === 'Use the alternate model.')
      ? 'alternate-plan-model'
      : 'test-plan-model';
    assert.equal(body.model, expectedModel);
    assert.equal(body.store, false);
    assert.equal(body.stream, true);
    assert(body.input.every((item) => item.role !== 'system'));
    assert.equal(body.previous_response_id, undefined);
    assert(body.tools.some((tool) => tool.type === 'namespace' && tool.tools.some((item) => item.name === 'list_accounts')));
    const result = body.input.find((item) => item.type === 'function_call_output');
    if (!result) {
      const tool = { type: 'function_call', call_id: 'list-1', name: 'list_accounts', namespace: 'mail', arguments: '{}' };
      return stream([{ type: 'response.completed', response: { output: [tool] } }]);
    }
    assert.equal(result.call_id, 'list-1');
    assert.equal(body.input.find((item) => item.call_id === 'list-1').namespace, 'mail');
    return stream([
      { type: 'response.output_text.delta', delta: body.model === 'alternate-plan-model' ? 'Alternate model reply' : 'ChatGPT plan test reply' },
      { type: 'response.completed', response: { output: [] } },
    ]);
  }
  throw new Error('Unexpected outbound request in isolated ChatGPT plan smoke test');
};
