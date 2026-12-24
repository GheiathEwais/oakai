// Classifies provider model catalogs by capability so the gateway can choose
// a model per task (chat, image, speech, ...) from what the account actually
// lists, instead of hard-coding ids. Sources, checked 2026-12-21:
// - OpenAI: GET /v1/models has no capability fields; families follow
//   https://developers.openai.com/api/docs/models/all (image, realtime, TTS,
//   transcription sections) and `shutdown_date` marks dying models.
// - Anthropic: GET /v1/models returns `capabilities` and `lifecycle`
//   (https://platform.claude.com/docs/en/api/models/list).
// - Gemini: GET /v1beta/models returns supportedGenerationMethods; image,
//   TTS, music and live families follow the Gemini API model docs.
// - Bedrock: ListFoundationModels returns input/output modalities.

export const KINDS = ['chat', 'image', 'imageEdit', 'video', 'speech', 'transcribe', 'live', 'music'];

const SPECIALISED = /-(healthcare|law|cyber|rosalind|codex)\b|computer-use|robotics|customtools|antigravity|deep-research|decision|aqa/;

/** Numbers in an id, for "newest first" ordering: gpt-6.2-sol > gpt-6-luna. */
export function version(id) {
  return (id.match(/\d+(?:\.\d+)?/g) || []).map(Number);
}
function newer(a, b) {
  const x = version(a), y = version(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? -1) !== (y[i] ?? -1)) return (y[i] ?? -1) - (x[i] ?? -1);
  }
  return a.localeCompare(b);
}
const dated = id => /-\d{4}-\d{2}-\d{2}$|-\d{8}$|-\d{2}-\d{4}$/.test(id);
const preview = id => /preview|experimental|-exp\b/.test(id);

/** The longest reply a model can write, for catalogs that don't say. */
export function knownMaxOutput(type, id) {
  if (type === 'openai') return /^gpt-4\.1/.test(id) ? 32768 : /^gpt-4/.test(id) ? 16384 : /^(gpt-[56]|chat-latest)/.test(id) ? 128000 : undefined;
  if (type === 'gemini') return 32768;
  if (type === 'anthropic' || (type === 'bedrock' && id.includes('anthropic.'))) {
    return /claude-[a-z]+-(5|4-[678])(\D|$)/.test(id) ? 128000 : /-4-5/.test(id) ? 64000 : undefined;
  }
  return undefined;
}

export function classifyOpenAI({ id, shutdown_date }, now = Date.now() / 1000) {
  // shutdown_date is a Unix time or date string; past it the model is gone.
  const end = typeof shutdown_date === 'number' ? shutdown_date : Date.parse(shutdown_date) / 1000;
  if (shutdown_date && end <= now) return { id, name: id, kind: 'other', retiring: true };
  const row = { id, name: id, retiring: !!shutdown_date };
  if (/^gpt-image-/.test(id)) return { ...row, kind: 'image', edit: true };
  if (/(^|-)tts(-|$)|^tts-1/.test(id)) return { ...row, kind: 'speech' };
  if (/^gpt-realtime-(whisper|translate)|^gpt-live-transcribe/.test(id)) return { ...row, kind: 'other' };
  if (/transcribe|^whisper-/.test(id)) return { ...row, kind: 'transcribe' };
  // Live voice uses the GPT-Live API; the older Realtime models need another one.
  if (/^gpt-live-[\d.]+/.test(id)) return { ...row, kind: 'live', transport: 'openai-live' };
  if (/^gpt-(realtime|live)/.test(id)) return { ...row, kind: 'other' };
  if (/^(gpt-audio|text-embedding|omni-moderation|davinci|babbage)|-search-api|^sora/.test(id)) return { ...row, kind: 'other' };
  if (/^(chat-latest|gpt-|o\d)/.test(id)) {
    return { ...row, kind: 'chat', vision: true, search: true, specialised: SPECIALISED.test(id) };
  }
  return { ...row, kind: 'other' };
}

export function classifyAnthropic(m) {
  const cap = m.capabilities || {};
  const row = { id: m.id, name: m.display_name || m.id, retiring: m.lifecycle === 'deprecated' };
  if (m.lifecycle === 'retired') return { ...row, kind: 'other' };
  return {
    ...row, kind: 'chat',
    ...(m.max_tokens > 0 ? { maxOutput: m.max_tokens } : {}),
    vision: cap.image_input?.supported !== false,
    pdf: cap.pdf_input?.supported === true,
    search: cap.server_tools?.web_search?.supported === true,
  };
}

export function classifyGemini(m) {
  const id = m.name.replace(/^models\//, '');
  const methods = m.supportedGenerationMethods || [];
  const row = { id, name: m.displayName || id, retiring: false };
  if (methods.includes('bidiGenerateContent')) {
    return { ...row, kind: /transcribe|translate|robotics/.test(id) ? 'other' : 'live', transport: 'gemini-live' };
  }
  if (methods.includes('predictLongRunning') && /veo/.test(id)) return { ...row, kind: 'video' };
  if (methods.includes('predict') && /imagen/.test(id)) return { ...row, kind: 'image' };
  if (!methods.includes('generateContent')) return { ...row, kind: 'other' };
  if (/-tts\b|-tts-/.test(id)) return { ...row, kind: 'speech' };
  if (/image|nano-banana/.test(id)) return { ...row, kind: 'image', edit: true };
  if (/^lyria/.test(id)) return { ...row, kind: 'music' };
  // Veo shut down on 2026-10-22; Omni Flash makes video through Interactions.
  if (/^gemini-omni-/.test(id)) return { ...row, kind: 'video', transport: 'gemini-interactions' };
  if (/transcribe/.test(id)) return { ...row, kind: 'transcribe' };
  if (/^(gemini|gemma)/.test(id) && !/embedding|omni/.test(id)) {
    return { ...row, kind: 'chat', ...(m.outputTokenLimit > 0 ? { maxOutput: m.outputTokenLimit } : {}), vision: true, pdf: true, search: /^gemini/.test(id), specialised: SPECIALISED.test(id) || /genie/.test(id) };
  }
  return { ...row, kind: 'other' };
}

/** Bedrock foundation models by declared modalities (ListFoundationModels). */
export function classifyBedrock(m) {
  const input = m.inputModalities || [], output = m.outputModalities || [];
  const row = { id: m.modelId, name: m.modelName || m.modelId, retiring: m.modelLifecycle?.status === 'LEGACY' };
  if (output.includes('EMBEDDING') || /rerank|embed/.test(m.modelId)) return { ...row, kind: 'other' };
  if (output.includes('VIDEO')) return { ...row, kind: 'video' };
  if (output.includes('IMAGE')) return { ...row, kind: input.includes('IMAGE') ? 'imageEdit' : 'image' };
  if (output.includes('SPEECH')) return { ...row, kind: 'live', transport: 'bedrock-sonic' };
  if (input.includes('SPEECH') && output.includes('TEXT')) return { ...row, kind: 'transcribe' };
  if (output.includes('TEXT')) return { ...row, kind: 'chat', vision: input.includes('IMAGE') };
  return { ...row, kind: 'other' };
}

// Within a kind, the providers' documented recommendations break ties
// before version order (checked 2026-12-21): OpenAI Flare for everyday image
// work, gpt-transcribe, GPT-Live for voice; Gemini Nano Banana
// 2.1 for images, 3.8 TTS, 3.8 Live, 3.5 Transcribe, Lyria 3.5 and Omni 1.2
// Flash for video. Ids the docs do not describe rank after documented ones.
const PREFER = {
  image: [/^gpt-image-[\d.]+-flare$/, /^gemini-nano-banana-2\.1$/, /^gpt-image-[\d.]+-sunburst$/, /flash-(lite-)?image$/],
  speech: [/^gpt-4o-mini-tts$/, /^gemini-3\.8-flash-tts$/, /^gemini-3\.8-flash-lite-tts$/, /mini-tts/],
  transcribe: [/^gpt-transcribe$/, /^gemini-3\.5-transcribe$/],
  live: [/^gpt-live-[\d.]+$/, /^gemini-3\.8-live$/],
  music: [/^lyria-3\.5$/, /^lyria-3-clip/],
  video: [/^gemini-omni-1\.2-flash$/, /^gemini-omni-[\d.]+-flash$/],
};
function rank(kind, id) {
  const list = PREFER[kind] || [];
  const i = list.findIndex(re => re.test(id));
  return i < 0 ? list.length : i;
}

/** Best model per kind: documented family preference first, then stable
 * over dated or preview ids, then not retiring, then newest version. */
export function pickTools(rows) {
  const out = {};
  const penalty = r => (preview(r.id) ? 2 : 0) + (dated(r.id) ? 1 : 0);
  for (const kind of KINDS) {
    if (kind === 'chat') continue;
    const best = rows.filter(r => r.kind === kind && r.available !== false)
      .sort((a, b) => rank(kind, a.id) - rank(kind, b.id) || penalty(a) - penalty(b) ||
        a.retiring - b.retiring || newer(a.id, b.id))[0];
    if (best) out[kind] = best.id;
  }
  if (rows.some(r => r.kind === 'chat' && r.search)) out.search = true;
  return out;
}
