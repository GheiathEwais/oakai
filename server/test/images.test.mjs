import test from 'node:test';
import assert from 'node:assert/strict';
import {
  anthropicTurn, bedrockImageBlocks, chatCompletionsTurn, geminiTurn,
  openaiResponsesTurn, parseImages, MAX_IMAGES_PER_TURN,
} from '../images.mjs';
import { converseInput } from '../bedrock.mjs';

const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(16)]);
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(16)]);
const image = (bytes, mime) => ({ mime, data: bytes.toString('base64') });

test('images must match their declared type, size and count', () => {
  assert.deepEqual(parseImages(undefined), []);
  const [parsed] = parseImages([image(png, 'image/png')]);
  assert.equal(parsed.mime, 'image/png');
  assert.ok(parsed.bytes.equals(png));
  for (const bad of [
    [image(png, 'image/jpeg')],
    [image(png, 'image/heic')],
    [{ mime: 'image/png', data: 'not base64!' }],
    [image(Buffer.from([0x89, 0x50]), 'image/png')],
    Array(MAX_IMAGES_PER_TURN + 1).fill(image(png, 'image/png')),
    'image',
  ]) assert.throws(() => parseImages(bad), { code: 'BAD_IMAGE' });
});

test('each provider receives images in its own content format', () => {
  const [img] = parseImages([image(jpeg, 'image/jpeg')]);
  const turn = { role: 'user', content: 'What is this?', images: [img] };
  const url = 'data:image/jpeg;base64,' + img.data;

  assert.deepEqual(openaiResponsesTurn(turn).content, [
    { type: 'input_text', text: 'What is this?' },
    { type: 'input_image', image_url: url },
  ]);
  assert.deepEqual(anthropicTurn(turn).content, [
    { type: 'image', source: { type: 'base64', media_type: 'image/jpeg', data: img.data } },
    { type: 'text', text: 'What is this?' },
  ]);
  assert.deepEqual(geminiTurn(turn), {
    role: 'user',
    parts: [{ inline_data: { mime_type: 'image/jpeg', data: img.data } }, { text: 'What is this?' }],
  });
  assert.deepEqual(chatCompletionsTurn(turn).content[1], { type: 'image_url', image_url: { url } });
  assert.deepEqual(bedrockImageBlocks(turn.images), [{ image: { format: 'jpeg', source: { bytes: img.bytes } } }]);

  // Text-only turns keep the plain string form the adapters used before.
  for (const f of [openaiResponsesTurn, anthropicTurn, chatCompletionsTurn]) {
    assert.deepEqual(f({ role: 'assistant', content: 'Hi' }), { role: 'assistant', content: 'Hi' });
  }
});

test('Bedrock merges repeated roles without losing images', () => {
  const [img] = parseImages([image(png, 'image/png')]);
  const input = converseInput({
    model: 'm',
    messages: [
      { role: 'user', content: 'first', images: [img] },
      { role: 'user', content: 'second', images: [img] },
    ],
  });
  assert.equal(input.messages.length, 1);
  const kinds = input.messages[0].content.map(b => (b.image ? 'image' : b.text));
  assert.deepEqual(kinds, ['image', 'image', 'first\n\nsecond']);
});
