import test from 'node:test';
import assert from 'node:assert/strict';
import { classifyAnthropic, classifyBedrock, classifyGemini, classifyOpenAI, pickTools } from '../catalog.mjs';
import { imageRequest, pcmToWav, readGeminiAudio, readImageResponse, speechRequest } from '../media.mjs';

const openai = ids => ids.map(id => classifyOpenAI(typeof id === 'string' ? { id } : id, 1_800_000_000));

test('OpenAI ids are grouped by documented family and retiring models rank last', () => {
  const rows = openai(['chat-latest', 'gpt-6.2-sol', 'gpt-6.2-sol-healthcare', 'gpt-image-2', 'gpt-image-2.6-flare',
    'gpt-image-2.6-sunburst', 'gpt-image-2.5-flare-2026-09-08', { id: 'tts-1', shutdown_date: 1_900_000_000 },
    { id: 'gpt-4o-mini-tts', shutdown_date: 1_900_000_000 }, 'gpt-transcribe', 'whisper-1', 'gpt-realtime-2.1',
    'gpt-realtime-2.1-mini', 'gpt-live-1.1', 'gpt-live-1.2', 'gpt-live-transcribe', 'gpt-realtime-whisper', 'text-embedding-3-large', { id: 'gpt-4.1', shutdown_date: 1_700_000_000 }]);
  const kind = id => rows.find(r => r.id === id).kind;
  assert.equal(kind('gpt-6.2-sol'), 'chat');
  assert.equal(rows.find(r => r.id === 'gpt-6.2-sol-healthcare').specialised, true);
  assert.equal(kind('gpt-realtime-whisper'), 'other');
  assert.equal(kind('gpt-realtime-2.1'), 'other');
  assert.equal(kind('gpt-live-transcribe'), 'other');
  assert.equal(kind('gpt-4.1'), 'other', 'past its shutdown date');
  assert.deepEqual(pickTools(rows), { image: 'gpt-image-2.6-flare', speech: 'gpt-4o-mini-tts',
    transcribe: 'gpt-transcribe', live: 'gpt-live-1.2', search: true });
});

test('Gemini follows methods first, then documented names', () => {
  const g = (name, methods = ['generateContent']) => classifyGemini({ name: 'models/' + name, supportedGenerationMethods: methods });
  const rows = [g('gemini-3.8-flash'), g('gemini-nano-banana-3'), g('gemini-nano-banana-2.1'), g('gemini-3.8-flash-tts'),
    g('gemini-3.8-live', ['bidiGenerateContent']), g('gemini-transcribe-live-1', ['bidiGenerateContent']),
    g('lyria-4'), g('lyria-3.5'), g('gemini-omni-1.2-flash'), g('gemini-embedding-2', ['embedContent']), g('genie-4', [])];
  assert.deepEqual(rows.map(r => r.kind), ['chat', 'image', 'image', 'speech', 'live', 'other', 'music', 'music', 'video', 'other', 'other']);
  assert.deepEqual(pickTools(rows), { image: 'gemini-nano-banana-2.1', video: 'gemini-omni-1.2-flash',
    speech: 'gemini-3.8-flash-tts', live: 'gemini-3.8-live', music: 'lyria-3.5', search: true });
});

test('Anthropic uses the capability flags and hides retired models', () => {
  const m = (id, extra) => ({ id, display_name: id, lifecycle: 'active', capabilities: {
    image_input: { supported: true }, pdf_input: { supported: true }, server_tools: { web_search: { supported: true } } }, ...extra });
  assert.deepEqual(classifyAnthropic(m('claude-haiku-5-5')), { id: 'claude-haiku-5-5', name: 'claude-haiku-5-5',
    retiring: false, kind: 'chat', vision: true, pdf: true, search: true });
  assert.equal(classifyAnthropic(m('old', { lifecycle: 'retired' })).kind, 'other');
  assert.equal(classifyAnthropic(m('dep', { lifecycle: 'deprecated' })).retiring, true);
});

test('Bedrock follows declared modalities', () => {
  const b = (modelId, inputModalities, outputModalities) => classifyBedrock({ modelId, inputModalities, outputModalities });
  assert.equal(b('us.stability.erase', ['TEXT', 'IMAGE'], ['IMAGE']).kind, 'imageEdit');
  assert.equal(b('amazon.nova-2-sonic-v1:0', ['SPEECH'], ['SPEECH', 'TEXT']).kind, 'live');
  assert.equal(b('mistral.voxtral-mini', ['SPEECH', 'TEXT'], ['TEXT']).kind, 'transcribe');
  assert.equal(b('cohere.embed-v4', ['TEXT'], ['EMBEDDING']).kind, 'other');
  assert.equal(b('anthropic.claude', ['TEXT', 'IMAGE'], ['TEXT']).vision, true);
});

test('image requests use each provider format; edits carry the source image', () => {
  const src = [{ mime: 'image/png', data: 'iVBORw0KGgo=' }];
  assert.deepEqual(imageRequest('openai', 'gpt-image-2.6-flare', { prompt: 'a fox', shape: 'portrait' }), {
    path: '/images/generations', body: { model: 'gpt-image-2.6-flare', prompt: 'a fox', n: 1, size: '1024x1536', quality: 'medium', output_format: 'png' } });
  assert.equal(imageRequest('openai', 'm', { prompt: 'x', images: src }).body.images[0].image_url, 'data:image/png;base64,iVBORw0KGgo=');
  const g = imageRequest('gemini', 'gemini-nano-banana-2.1', { prompt: 'a fox', images: src, shape: 'landscape' });
  assert.equal(g.path, '/models/gemini-nano-banana-2.1:generateContent');
  assert.deepEqual(g.body.generationConfig, { responseModalities: ['TEXT', 'IMAGE'], imageConfig: { aspectRatio: '3:2' } });
  assert.deepEqual(g.body.contents[0].parts.at(-1), { text: 'a fox' });
  assert.throws(() => imageRequest('openai', 'm', { prompt: ' ' }), { code: 'INVALID_INPUT' });
  assert.throws(() => imageRequest('anthropic', 'm', { prompt: 'x' }), { code: 'NO_TOOL' });
});

test('image responses keep pictures and refusal text', () => {
  assert.deepEqual(readImageResponse('openai', { data: [{ b64_json: 'AAA' }], usage: { output_tokens: 3 } }),
    { images: [{ mime: 'image/png', data: 'AAA' }], text: '', usage: { output_tokens: 3 } });
  const r = readImageResponse('gemini', { candidates: [{ content: { parts: [{ text: 'Here', thought: true }, { text: 'Done' },
    { inlineData: { mimeType: 'image/jpeg', data: 'BBB' } }] }, finishReason: 'STOP' }] });
  assert.deepEqual([r.images, r.text], [[{ mime: 'image/jpeg', data: 'BBB' }], 'Done']);
});

test('speech requests pick a valid voice; Gemini PCM becomes WAV', () => {
  assert.equal(speechRequest('openai', 'gpt-4o-mini-tts', { text: 'hi', voice: 'bogus' }).body.voice, 'marin');
  assert.equal(speechRequest('openai', 'tts-1', { text: 'hi', voice: 'marin' }).body.voice, 'alloy');
  assert.equal(speechRequest('gemini', 'g', { text: 'hi', voice: 'Puck' }).body.generationConfig.speechConfig
    .voiceConfig.prebuiltVoiceConfig.voiceName, 'Puck');
  const pcm = Buffer.from([1, 0, 2, 0]);
  const wav = readGeminiAudio({ candidates: [{ content: { parts: [{ inlineData: { mimeType: 'audio/L16;codec=pcm;rate=24000', data: pcm.toString('base64') } }] } }] });
  assert.equal(wav.toString('latin1', 0, 4), 'RIFF');
  assert.equal(wav.readUInt32LE(24), 24000);
  assert.deepEqual(wav.subarray(44), pcm);
  const already = pcmToWav(pcm);
  assert.deepEqual(readGeminiAudio({ candidates: [{ content: { parts: [{ inlineData: { mimeType: 'audio/wav', data: already.toString('base64') } }] } }] }), already);
});
