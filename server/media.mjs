// Request builders and response readers for generated media. Pure functions,
// free of credentials and HTTP, so they can be unit-tested anywhere.
// OpenAI: https://developers.openai.com/api/docs/guides/image-generation and
//   https://developers.openai.com/api/docs/guides/text-to-speech
// Gemini: native image output and speech generation through generateContent.

function check(ok, code) {
  if (!ok) throw Object.assign(new Error(code), { code });
}

export const MAX_PROMPT = 4000;
export const MAX_SPEECH_CHARS = 4000;
export const SHAPES = {
  square: { openai: '1024x1024', gemini: '1:1' },
  portrait: { openai: '1024x1536', gemini: '2:3' },
  landscape: { openai: '1536x1024', gemini: '3:2' },
};

export function imageRequest(type, model, { prompt, images = [], shape = 'square' }) {
  check(typeof prompt === 'string' && prompt.trim() && prompt.length <= MAX_PROMPT, 'INVALID_INPUT');
  check(Object.hasOwn(SHAPES, shape), 'INVALID_INPUT');
  if (type === 'openai') {
    // Medium quality: Flare's everyday tier; usage is read back for spend.
    const body = { model, prompt, n: 1, size: SHAPES[shape].openai, quality: 'medium', output_format: 'png' };
    if (!images.length) return { path: '/images/generations', body };
    return {
      path: '/images/edits',
      body: { ...body, images: images.map(i => ({ image_url: `data:${i.mime};base64,${i.data}` })) },
    };
  }
  if (type === 'gemini') {
    return {
      path: '/models/' + encodeURIComponent(model) + ':generateContent',
      body: {
        contents: [{ role: 'user', parts: [
          ...images.map(i => ({ inline_data: { mime_type: i.mime, data: i.data } })),
          { text: prompt },
        ] }],
        generationConfig: { responseModalities: ['TEXT', 'IMAGE'], imageConfig: { aspectRatio: SHAPES[shape].gemini } },
      },
    };
  }
  check(false, 'NO_TOOL');
}

/** Returns {images:[{mime,data}], text, usage}; a refusal has text but no image. */
export function readImageResponse(type, json) {
  if (type === 'openai') {
    const images = (json?.data || []).filter(d => typeof d.b64_json === 'string')
      .map(d => ({ mime: 'image/png', data: d.b64_json }));
    return { images, text: '', usage: json?.usage || null };
  }
  const candidate = json?.candidates?.[0];
  const parts = candidate?.content?.parts || [];
  const images = [], text = [];
  for (const p of parts) {
    const inline = p.inlineData || p.inline_data;
    if (inline?.data && /^image\//.test(inline.mimeType || inline.mime_type)) {
      images.push({ mime: inline.mimeType || inline.mime_type, data: inline.data });
    } else if (typeof p.text === 'string' && !p.thought) text.push(p.text);
  }
  return { images, text: text.join('').trim(), usage: json?.usageMetadata || null, blocked: candidate?.finishReason };
}

// Defaults follow each provider's recommended voices.
export const VOICES = {
  openai: ['marin', 'cedar', 'alloy', 'ash', 'ballad', 'coral', 'echo', 'fable', 'nova', 'onyx', 'sage', 'shimmer', 'verse'],
  gemini: ['Kore', 'Puck', 'Charon', 'Fenrir', 'Aoede', 'Leda', 'Orus', 'Zephyr', 'Callirrhoe', 'Autonoe',
    'Enceladus', 'Iapetus', 'Umbriel', 'Algieba', 'Despina', 'Erinome', 'Algenib', 'Rasalgethi', 'Laomedeia',
    'Achernar', 'Alnilam', 'Schedar', 'Gacrux', 'Pulcherrima', 'Achird', 'Zubenelgenubi', 'Vindemiatrix',
    'Sadachbia', 'Sadaltager'],
};

export function speechRequest(type, model, { text, voice }) {
  check(typeof text === 'string' && text.trim() && text.length <= MAX_SPEECH_CHARS, 'INVALID_INPUT');
  const voices = VOICES[type];
  check(voices, 'NO_TOOL');
  const name = voices.includes(voice) ? voice : voices[0];
  if (type === 'openai') {
    // tts-1 voices are a subset; fall back to alloy for those models.
    const safe = /^tts-1/.test(model) && ['marin', 'cedar', 'ballad', 'verse'].includes(name) ? 'alloy' : name;
    return { path: '/audio/speech', body: { model, input: text, voice: safe, response_format: 'mp3' }, voice: safe };
  }
  return {
    path: '/models/' + encodeURIComponent(model) + ':generateContent',
    voice: name,
    body: {
      contents: [{ role: 'user', parts: [{ text }] }],
      generationConfig: {
        responseModalities: ['AUDIO'],
        speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: name } } },
      },
    },
  };
}

/** Gemini returns raw 16-bit little-endian PCM; browsers and players need a WAV header. */
export function pcmToWav(pcm, rate = 24000, channels = 1) {
  const header = Buffer.alloc(44);
  header.write('RIFF', 0, 'latin1');
  header.writeUInt32LE(36 + pcm.length, 4);
  header.write('WAVEfmt ', 8, 'latin1');
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20);
  header.writeUInt16LE(channels, 22);
  header.writeUInt32LE(rate, 24);
  header.writeUInt32LE(rate * channels * 2, 28);
  header.writeUInt16LE(channels * 2, 32);
  header.writeUInt16LE(16, 34);
  header.write('data', 36, 'latin1');
  header.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([header, pcm]);
}

export function readGeminiAudio(json) {
  const part = (json?.candidates?.[0]?.content?.parts || []).find(p => (p.inlineData || p.inline_data)?.data);
  check(part, 'NO_AUDIO');
  const inline = part.inlineData || part.inline_data;
  const mime = inline.mimeType || inline.mime_type || '';
  const bytes = Buffer.from(inline.data, 'base64');
  // 3.8 TTS returns WAV already; older models return raw audio/l16 PCM.
  if (/wav/.test(mime) || bytes.toString('latin1', 0, 4) === 'RIFF') return bytes;
  const rate = Number(/rate=(\d+)/.exec(mime)?.[1]) || 24000;
  return pcmToWav(bytes, rate);
}
