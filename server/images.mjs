// Same contract as local.mjs check(), kept here so this module stays free of
// private configuration and can be unit-tested anywhere.
function check(ok, code) {
  if (!ok) throw Object.assign(new Error(code), { code });
}

// Photos are downscaled on the device (longest side 1568 px), so a few
// hundred KB is typical. These limits bound memory per request.
export const MAX_IMAGES_PER_TURN = 4;
export const MAX_IMAGES_PER_CHAT = 16;
export const MAX_IMAGE_BYTES = 3_000_000;
export const MAX_BODY_BYTES = 12_000_000;

const signatures = {
  'image/jpeg': b => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff,
  'image/png': b => b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47,
  'image/webp': b => b.toString('latin1', 0, 4) === 'RIFF' && b.toString('latin1', 8, 12) === 'WEBP',
  'image/gif': b => b.toString('latin1', 0, 4) === 'GIF8',
};

/** Validates one turn's images; the declared type must match the bytes. */
export function parseImages(images) {
  if (images == null) return [];
  check(Array.isArray(images) && images.length <= MAX_IMAGES_PER_TURN, 'BAD_IMAGE');
  return images.map(image => {
    check(image && typeof image.data === 'string' && Object.hasOwn(signatures, image.mime), 'BAD_IMAGE');
    check(image.data.length <= Math.ceil(MAX_IMAGE_BYTES / 3) * 4 && /^[A-Za-z0-9+/]+={0,2}$/.test(image.data), 'BAD_IMAGE');
    const bytes = Buffer.from(image.data, 'base64');
    check(bytes.length >= 12 && bytes.length <= MAX_IMAGE_BYTES && signatures[image.mime](bytes), 'BAD_IMAGE');
    return { mime: image.mime, data: image.data, bytes };
  });
}

const dataUrl = image => `data:${image.mime};base64,${image.data}`;

/** A user turn with images in the provider's content format; text-only turns stay strings. */
export function openaiResponsesTurn(turn) {
  if (!turn.images?.length) return { role: turn.role, content: turn.content };
  return {
    role: turn.role,
    content: [
      { type: 'input_text', text: turn.content },
      ...turn.images.map(image => ({ type: 'input_image', image_url: dataUrl(image) })),
    ],
  };
}

export function anthropicTurn(turn) {
  if (!turn.images?.length) return { role: turn.role, content: turn.content };
  return {
    role: turn.role,
    content: [
      ...turn.images.map(image => ({ type: 'image', source: { type: 'base64', media_type: image.mime, data: image.data } })),
      { type: 'text', text: turn.content },
    ],
  };
}

export function geminiTurn(turn) {
  return {
    role: turn.role === 'user' ? 'user' : 'model',
    parts: [
      ...(turn.images ?? []).map(image => ({ inline_data: { mime_type: image.mime, data: image.data } })),
      { text: turn.content },
    ],
  };
}

/** OpenAI-compatible chat completions, used by LM Studio. */
export function chatCompletionsTurn(turn) {
  if (!turn.images?.length) return { role: turn.role, content: turn.content };
  return {
    role: turn.role,
    content: [
      { type: 'text', text: turn.content },
      ...turn.images.map(image => ({ type: 'image_url', image_url: { url: dataUrl(image) } })),
    ],
  };
}

/** Bedrock Converse image blocks take raw bytes and a short format name. */
export function bedrockImageBlocks(images) {
  return (images ?? []).map(image => ({ image: { format: image.mime.slice(6), source: { bytes: image.bytes } } }));
}
