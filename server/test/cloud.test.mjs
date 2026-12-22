import test from 'node:test';
import assert from 'node:assert/strict';
import { parseCloudStream } from '../cloud-stream.mjs';

// Only protocol bytes cross this boundary. No application config, credentials or HTTP.
function read(text, chunkSize = Infinity) {
  const bytes = new TextEncoder().encode(text);
  function* chunks() {
    for (let i = 0; i < bytes.length; i += chunkSize) yield bytes.subarray(i, i + chunkSize);
  }
  return parseCloudStream(ReadableStream.from(chunks()));
}

const frame = event => 'data: ' + JSON.stringify(event) + '\n\n';
const collect = events => Array.fromAsync(read(events.map(frame).join('')));
const complete = { type: 'response.completed' };
const messageStop = { type: 'message_stop' };
const stopReason = stop_reason => ({ type: 'message_delta', delta: { stop_reason } });
const finishReason = finishReason => ({ candidates: [{ finishReason }] });
const incomplete = reason => ({ type: 'response.incomplete', response: { incomplete_details: { reason } } });

test('OpenAI deltas survive UTF-8 and CRLF boundaries, with whitespace preserved', async () => {
  const wire = [
    ': keep-alive', 'event: response.output_text.delta', 'data:{"type":"response.output_text.delta","delta":"∑🌍"}',
    '', 'data: ', '', 'data: {"type":"response.output_text.delta","delta":"  \\n"}',
    '', 'data: {"type":"response.output_text.done","text":"∑🌍  \\n"}', '',
    'data: {"type":"response.completed"}', '', 'data: [DONE]', '',
  ].join('\r\n');
  for (const size of [1, 2, 11, Infinity]) {
    assert.deepEqual(await Array.fromAsync(read(wire, size)), ['∑🌍', '  \n']);
  }
});

test('Anthropic emits text and thinking deltas and waits for message_stop', async () => {
  const events = [
    { type: 'message_start' },
    { type: 'content_block_delta', delta: { type: 'thinking_delta', thinking: '∅' } },
    { type: 'ping' },
    { type: 'content_block_delta', delta: { type: 'text_delta', text: '✓' } },
    { type: 'content_block_delta', delta: { type: 'input_json_delta', partial_json: '{}' } },
    stopReason('end_turn'),
  ];
  assert.deepEqual(await collect([...events, messageStop]), [{ thinking: '∅' }, '✓']);
  await assert.rejects(collect(events), { code: 'STREAM_LOST' });
});

test('Gemini yields visible and thinking parts of the first candidate, including its final text', async () => {
  const content = { parts: [{ text: 'α' }, { thought: true, text: 'β' }, { text: 'γ' }] };
  assert.deepEqual(await collect([
    { candidates: [{ content }, { content }] },
    { candidates: [{ content: { parts: [{ text: 'δ' }] }, finishReason: 'STOP' }] },
    { usageMetadata: {} },
  ]), ['α', { thinking: 'β' }, 'γ', 'δ']);
});

test('a missing terminator never promotes partial output to a completed response', async () => {
  const iterator = read(frame({ type: 'response.output_text.delta', delta: 'α' }) + 'data: [DONE]\n\n');
  assert.deepEqual(await iterator.next(), { value: 'α', done: false });
  await assert.rejects(iterator.next(), { code: 'STREAM_LOST' });
  await assert.rejects(collect([finishReason('FINISH_REASON_UNSPECIFIED')]), { code: 'STREAM_LOST' });
  await assert.rejects(Array.fromAsync(read('data: {"type":"response.compl')), { code: 'STREAM_LOST' });
});

test('token and context limits override later completion markers', async () => {
  for (const event of [
    incomplete('max_output_tokens'), incomplete('max_messages'), stopReason('max_tokens'),
    stopReason('model_context_window_exceeded'), finishReason('MAX_TOKENS'), finishReason('CONTINUATION'),
  ]) await assert.rejects(collect([event, complete]), { code: 'OUTPUT_LIMIT' });
});

test('safety and refusal events stop before returning blocked content', async () => {
  for (const event of [
    { type: 'response.refusal.delta', delta: '∅' }, { type: 'response.refusal.done' },
    { type: 'response.content_part.added', part: { type: 'refusal' } }, incomplete('content_filter'),
    stopReason('refusal'), { promptFeedback: { blockReason: 'SAFETY' } },
    finishReason('RECITATION'), finishReason('PROHIBITED_CONTENT'), finishReason('SPII'),
    { candidates: [{ content: { parts: [{ text: '∅' }] }, finishReason: 'SAFETY' }] },
  ]) await assert.rejects(read(frame(event)).next(), { code: 'OUTPUT_FILTERED', message: 'OUTPUT_FILTERED' });
});

test('provider errors and invalid event shapes are sanitized', async () => {
  for (const event of [
    { type: 'error' }, { type: 'response.failed' }, { error: { message: '∅' } },
    { type: 'response.output_text.delta', delta: {} }, { candidates: [{ content: { parts: {} } }] },
    stopReason('pause_turn'), finishReason('OTHER'), finishReason('MALFORMED_FUNCTION_CALL'), null,
  ]) await assert.rejects(collect([event, complete]), { code: 'PROVIDER', message: 'PROVIDER' });
  await assert.rejects(Array.fromAsync(read('data: {"∅":}\n\n')), { code: 'PROVIDER', message: 'PROVIDER' });
});
