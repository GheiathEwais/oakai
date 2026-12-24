import { readUsage } from './spend.mjs';

function fail(code) {
  throw Object.assign(new Error(code), { code });
}

const filtered = new Set([
  'SAFETY', 'RECITATION', 'BLOCKLIST', 'PROHIBITED_CONTENT', 'SPII', 'ESCALATION',
  'IMAGE_SAFETY', 'IMAGE_PROHIBITED_CONTENT', 'IMAGE_RECITATION', 'PUP_LIMITED_DISABLED',
]);

function decodeEvent(data) {
  let event;
  // JSON.parse errors can quote provider content. Expose only the protocol code.
  try { event = JSON.parse(data); }
  catch { fail('PROVIDER'); }
  if (!event || typeof event !== 'object' || Array.isArray(event)) fail('PROVIDER');
  return event;
}

function validateEvent(event, candidate) {
  const reason = event.response?.incomplete_details?.reason;
  const stop = event.type === 'message_delta' ? event.delta?.stop_reason : undefined;
  const finish = candidate?.finishReason;
  const blocked = event.promptFeedback?.blockReason;
  if (event.type === 'response.refusal.delta' || event.type === 'response.refusal.done' ||
      event.part?.type === 'refusal' || reason === 'content_filter' ||
      event.error?.code === 'content_filter' || stop === 'refusal' || filtered.has(finish) ||
      (blocked && blocked !== 'BLOCK_REASON_UNSPECIFIED')) fail('OUTPUT_FILTERED');
  if (event.error || event.type === 'error' || event.type === 'response.failed') fail('PROVIDER');
  if (event.type === 'response.incomplete') {
    if (reason && !['max_output_tokens', 'max_messages'].includes(reason)) fail('PROVIDER');
    fail('OUTPUT_LIMIT');
  }
  if (stop === 'max_tokens' || stop === 'model_context_window_exceeded' ||
      finish === 'MAX_TOKENS' || finish === 'CONTINUATION') fail('OUTPUT_LIMIT');
  if (stop && !['end_turn', 'stop_sequence'].includes(stop)) fail('PROVIDER');
  if (finish && !['STOP', 'FINISH_REASON_UNSPECIFIED'].includes(finish)) fail('PROVIDER');
}

// These providers send one JSON payload per SSE data line. Decode UTF-8 before
// splitting lines because both a character and an event can cross chunk boundaries.
// Yields either strings (text) or {thinking: string} objects for thinking blocks.
// Token counts go to onUsage, before a limit or refusal can end the stream.
export async function* parseCloudStream(body, onUsage) {
  let pending = '';
  let completed = false;
  for await (const chunk of body.pipeThrough(new TextDecoderStream())) {
    const lines = (pending + chunk).split('\n');
    pending = lines.pop();
    for (const line of lines) {
      if (!line.startsWith('data:')) continue;
      const data = line.slice(5).trim();
      if (!data || data === '[DONE]') continue;
      const event = decodeEvent(data);
      const candidate = event.candidates?.[0];
      const usage = onUsage && readUsage(event);
      if (usage) onUsage(usage);
      validateEvent(event, candidate);
      // OpenAI Responses API - text
      if (event.type === 'response.output_text.delta') {
        if (typeof event.delta !== 'string') fail('PROVIDER');
        if (event.delta) yield event.delta;
      }
      // OpenAI Responses API - reasoning summary
      if (event.type === 'response.reasoning_summary_text.delta') {
        if (typeof event.delta !== 'string') fail('PROVIDER');
        if (event.delta) yield { thinking: event.delta };
      }
      // Anthropic - text
      if (event.type === 'content_block_delta' && event.delta?.type === 'text_delta') {
        if (typeof event.delta.text !== 'string') fail('PROVIDER');
        if (event.delta.text) yield event.delta.text;
      }
      // Anthropic - thinking
      if (event.type === 'content_block_delta' && event.delta?.type === 'thinking_delta') {
        if (typeof event.delta.thinking !== 'string') fail('PROVIDER');
        if (event.delta.thinking) yield { thinking: event.delta.thinking };
      }
      // Gemini - parts (text and thinking)
      const parts = candidate?.content?.parts ?? [];
      if (!Array.isArray(parts)) fail('PROVIDER');
      for (const part of parts) {
        if (part?.text != null && typeof part.text !== 'string') fail('PROVIDER');
        if (part?.text) {
          if (part.thought) yield { thinking: part.text };
          else yield part.text;
        }
      }
      if (event.type === 'message_stop' || event.type === 'response.completed' || candidate?.finishReason === 'STOP') {
        completed = true;
      }
    }
  }
  if (!completed) fail('STREAM_LOST');
}
