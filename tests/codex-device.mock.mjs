#!/usr/local/bin/node
import assert from 'node:assert/strict';
import { createInterface } from 'node:readline';

assert.equal(process.env.OPENAI_API_KEY, undefined);
assert.equal(process.env.DATABASE_URL, undefined);
assert.ok(process.argv.includes('--stdio'));
assert.ok(process.argv.includes('shell_tool'));

let pending = false;
let connected = false;
let polls = 0;
const send = (message) => process.stdout.write(JSON.stringify(message) + '\n');
const notify = (method, params) => send({ method, params });
const replyTo = (id, result) => send({ id, result });
const account = () => ({ account: connected ? { type: 'chatgpt', email: 'preview@example.org', planType: 'plus' } : null, requiresOpenaiAuth: true });

for await (const line of createInterface({ input: process.stdin })) {
  const { id, method, params, result, error } = JSON.parse(line);
  if (id === 'deny') {
    assert.equal(error.code, -32601);
    continue;
  }
  if (id === 'call') {
    assert.equal(result.success, true);
    assert.equal(result.contentItems[0].type, 'inputText');
    assert.equal(typeof JSON.parse(result.contentItems[0].text), 'object');
    notify('item/agentMessage/delta', { threadId: 'thread', turnId: 'turn', itemId: 'reply', delta: 'DaMail via Codex.' });
    notify('turn/completed', { threadId: 'thread', turn: { id: 'turn', status: 'completed' } });
    continue;
  }
  switch (method) {
    case 'initialize':
      assert.equal(params.capabilities.experimentalApi, true);
      replyTo(id, {});
      break;
    case 'initialized':
      break;
    case 'account/login/start':
      assert.deepEqual(params, { type: 'chatgptDeviceCode' });
      pending = true;
      polls = 0;
      replyTo(id, { type: 'chatgptDeviceCode', loginId: 'login', verificationUrl: 'https://auth.openai.com/codex/device', userCode: 'TEST-CODE' });
      break;
    case 'account/login/cancel':
      assert.equal(params.loginId, 'login');
      pending = false;
      replyTo(id, { status: 'canceled' });
      break;
    case 'account/read':
      if (pending && ++polls >= 3) {
        pending = false;
        connected = true;
        notify('account/login/completed', { loginId: 'login', success: true, error: null });
      }
      replyTo(id, account());
      break;
    case 'account/logout':
      connected = false;
      replyTo(id, {});
      break;
    case 'model/list':
      assert.equal(connected, true);
      replyTo(id, { data: [
        { model: 'test-codex', displayName: 'Test Codex', hidden: false, isDefault: true },
        { model: 'hidden', displayName: 'Hidden', hidden: true, isDefault: false },
      ] });
      break;
    case 'thread/start':
      assert.equal(params.ephemeral, true);
      assert.equal(params.approvalPolicy, 'never');
      assert.equal(params.sandbox, 'read-only');
      assert.ok(params.dynamicTools.some((tool) => tool.name === 'get_stats' && tool.type === 'function'));
      replyTo(id, { thread: { id: 'thread' } });
      break;
    case 'turn/start':
      assert.equal(params.threadId, 'thread');
      assert.match(params.input[0].text, /Say hello/);
      replyTo(id, { turn: { id: 'turn' } });
      send({ id: 'deny', method: 'item/commandExecution/requestApproval', params: {} });
      send({ id: 'call', method: 'item/tool/call', params: { threadId: 'thread', turnId: 'turn', callId: 'get-stats', tool: 'get_stats', arguments: {} } });
      break;
    case 'thread/unsubscribe':
      replyTo(id, {});
      break;
    default:
      throw new Error('Unexpected Codex request: ' + method);
  }
}
