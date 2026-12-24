import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { chatCost, chatReserve, createLedger } from '../spend.mjs';
import { parseCloudStream } from '../cloud-stream.mjs';
import { bedrockText } from '../bedrock.mjs';
import { knownMaxOutput } from '../catalog.mjs';

const stream = events => ReadableStream.from(events.map(e => new TextEncoder().encode('data: ' + JSON.stringify(e) + '\n\n')));
async function usageOf(events) {
  let usage;
  const run = Array.fromAsync(parseCloudStream(stream(events), u => { usage = { ...usage, ...u }; }));
  const code = await run.then(() => null, e => e.code);
  return { usage, code };
}

test('costs follow each model price, cached input and unknown models', () => {
  assert.equal(chatCost('openai', 'chat-latest', { input: 1000, output: 100 }), 8000);
  assert.equal(chatCost('openai', 'gpt-6.2-sol', { input: 1000, cached: 500, output: 100 }), 2050);
  assert.equal(chatCost('openai', 'gpt-4o-mini-2024-07-18', { input: 1000, output: 1000 }), 750);
  assert.equal(chatCost('anthropic', 'claude-opus-5-5', { input: 1000, output: 100 }), 6000);
  assert.equal(chatCost('bedrock', 'us.anthropic.claude-haiku-5-5', { input: 1000, output: 1000 }), 660);
  assert.equal(chatCost('gemini', 'gemini-4-hydrogen', { input: 1000, output: 1000 }), 9000);
  assert.equal(chatCost('openai', 'something-new', { input: 0, output: 1 }), 180);
  assert.equal(chatCost('openai', 'gpt-6-luna', { input: 5 }), null);
  assert.equal(chatCost('openai', 'gpt-6-luna', undefined), null);
});

test('usage is read from every provider, also when the reply is cut off', async () => {
  const usage = { input_tokens: 10, output_tokens: 5, input_tokens_details: { cached_tokens: 4, cache_write_tokens: 0 } };
  for (const [type, code] of [['response.completed', null], ['response.incomplete', 'OUTPUT_LIMIT']]) {
    const got = await usageOf([{ type, response: { usage, incomplete_details: { reason: 'max_output_tokens' } } }]);
    assert.deepEqual(got, { usage: { input: 10, output: 5, cached: 4, extra: 0 }, code });
  }
  for (const [stop_reason, code] of [['end_turn', null], ['max_tokens', 'OUTPUT_LIMIT']]) {
    assert.deepEqual(await usageOf([
      { type: 'message_start', message: { usage: { input_tokens: 7, output_tokens: 1 } } },
      { type: 'message_delta', delta: { stop_reason }, usage: { output_tokens: 9 } }, { type: 'message_stop' },
    ]), { usage: { input: 7, output: 9 }, code });
  }
  const usageMetadata = { promptTokenCount: 3, candidatesTokenCount: 2, thoughtsTokenCount: 6 };
  for (const [finishReason, code] of [['STOP', null], ['MAX_TOKENS', 'OUTPUT_LIMIT']]) {
    assert.deepEqual(await usageOf([{ candidates: [{ finishReason }], usageMetadata }]),
      { usage: { input: 3, cached: 0, output: 8 }, code });
  }
});

test('Bedrock keeps the text of a cut-off reply, then reports the limit and usage', async () => {
  let usage;
  const events = ReadableStream.from([
    { contentBlockDelta: { delta: { text: 'Half' } } }, { messageStop: { stopReason: 'max_tokens' } },
    { metadata: { usage: { inputTokens: 4, outputTokens: 2 } } },
  ]);
  const reply = bedrockText(events, undefined, u => { usage = u; });
  assert.equal((await reply.next()).value, 'Half');
  await assert.rejects(reply.next(), { code: 'OUTPUT_LIMIT' });
  assert.deepEqual(usage, { input: 4, output: 2 });
});

test('the ledger keeps a separate cap per provider and settles once', () => {
  const dir = mkdtempSync(join(tmpdir(), 'oakai-'));
  try {
    const file = join(dir, 'spend.json');
    const reserve = createLedger(file, { openai: 1000, gemini: 1000 });
    const read = () => JSON.parse(readFileSync(file, 'utf8'));
    const settle = reserve('openai', 900);
    assert.throws(() => reserve('openai', 200), { code: 'TEST_BUDGET' });
    reserve('gemini', 1000);
    settle(null);
    settle(50);
    settle(0);
    assert.deepEqual(read(), { openai: { microUSD: 50, calls: 1 }, gemini: { microUSD: 1000, calls: 1 } });
    assert.throws(() => reserve('other', 1), { code: 'TEST_POLICY' });
  } finally { rmSync(dir, { recursive: true }); }
});

test('reserves cover the full reply, and known limits match the docs', () => {
  assert.equal(chatReserve('openai', 'chat-latest', { bytes: 300, turns: 1, images: 0, maxTokens: 4096 }), 164 * 5 + 4096 * 30);
  assert.equal(knownMaxOutput('openai', 'gpt-6.2-sol'), 128000);
  assert.equal(knownMaxOutput('openai', 'gpt-4o-mini'), 16384);
  assert.equal(knownMaxOutput('bedrock', 'us.anthropic.claude-haiku-5-5'), 128000);
  assert.equal(knownMaxOutput('anthropic', 'claude-haiku-4-5-20251001'), 64000);
  assert.equal(knownMaxOutput('bedrock', 'amazon.nova-pro-v1:0'), undefined);
});
