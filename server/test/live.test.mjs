import test from 'node:test';
import assert from 'node:assert/strict';
import { liveRequest, readLiveSession, superviseLive, liveCost, LIVE_RESERVE } from '../live.mjs';
import { mergeOverrides } from '../overrides.mjs';

const sdp = 'v=0'.padEnd(200, '.');

test('live requests follow the documented shape and the Search setting', () => {
  const on = liveRequest('gpt-live-1.2', { sdp, search: true });
  assert.equal(on.session.model, 'gpt-live-1.2');
  assert.deepEqual(on.transport, { type: 'webrtc', sdp });
  assert.deepEqual(on.session.delegation.responses.tools, [{ type: 'web_search' }]);
  assert.equal('tools' in liveRequest('gpt-live-1.2', { sdp }).session.delegation.responses, false);
  assert.throws(() => liveRequest('gpt-realtime-2.1', { sdp }), { code: 'NO_TOOL' });
  assert.throws(() => liveRequest('gpt-live-1.2', { sdp: 'short' }), { code: 'BAD_REQUEST' });
});

test('live answers need a session id and an SDP answer', () => {
  assert.deepEqual(readLiveSession({ session: { id: 's1' }, transport: { sdp: 'a' } }), { id: 's1', sdp: 'a' });
  assert.throws(() => readLiveSession({ id: 's1', transport: { sdp: 'a' } }), { code: 'PROVIDER' });
});

test('an owner session is closed at its limit and settled to reported time', async () => {
  let socket;
  class Socket extends EventTarget {
    constructor() { super(); this.sent = []; socket = this; }
    send(x) { this.sent.push(JSON.parse(x).type); }
    close() { this.dispatchEvent(new Event('close')); }
  }
  const settled = [];
  const ended = superviseLive({ id: 's1', headers: {}, settle: x => settled.push(x), seconds: 0.01, Socket });
  await new Promise(r => setTimeout(r, 40));
  assert.deepEqual(socket.sent, ['session.close']);
  socket.dispatchEvent(new MessageEvent('message', { data: '{"type":"session.closed","usage":{"seconds":60}}' }));
  assert.equal(await ended, true);
  assert.deepEqual(settled, [liveCost(60)]);
  const lost = superviseLive({ id: 's2', headers: {}, settle: () => assert.fail(), Socket });
  socket.close();
  assert.equal(await lost, false);
  assert.ok(liveCost(300) <= LIVE_RESERVE);
});

test('tool overrides can be set, kept and cleared', () => {
  const now = { image: 'a', speech: 'b' };
  assert.deepEqual(mergeOverrides(now, { image: null }), { speech: 'b' });
  assert.deepEqual(mergeOverrides(now, { image: '' }), { speech: 'b' });
  assert.deepEqual(mergeOverrides(now, { live: 'c' }), { ...now, live: 'c' });
  assert.throws(() => mergeOverrides(now, { image: 4 }), { code: 'BAD_REQUEST' });
});
