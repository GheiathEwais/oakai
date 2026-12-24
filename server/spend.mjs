// Prices and the development spending ledger for the owner's own keys.
import { check } from './check.mjs';

// US$ per million tokens, which equals micro-USD per token: [input, cached
// input, output], standard tier. The longest matching prefix wins. Checked
// 2026-12-24 on each provider's pricing page. Gemini Flash uses the higher
// price that starts 2027-01-01.
const PRICES = {
  openai: {
    'gpt-6.3-astra': [8, 0.4, 40], 'gpt-6.2-astra': [8, 0.4, 40], 'gpt-6-astra': [10, 1, 50],
    'gpt-6.2-sol': [2, 0.1, 10], 'gpt-6.1-sol': [2, 0.1, 10], 'gpt-6-sol': [2, 0.2, 10],
    'gpt-6.1-terra': [1, 0.05, 5], 'gpt-6-luna': [0.1, 0.01, 0.5],
    'gpt-5.6-sol': [5, 0.5, 30], 'gpt-5.6-terra': [2, 0.2, 12], 'gpt-5.6-luna': [0.2, 0.02, 1.2],
    'gpt-5.5': [5, 0.5, 30], 'gpt-5.4': [2.5, 0.25, 15],
    'gpt-5.4-mini': [0.75, 0.075, 4.5], 'gpt-5.4-nano': [0.2, 0.02, 1.25],
    'gpt-5.2': [1.75, 0.175, 14], 'gpt-5.1': [1.25, 0.125, 10],
    'gpt-5.5-pro': [30, 30, 180], 'gpt-5.4-pro': [30, 30, 180], 'gpt-5.2-pro': [21, 21, 168],
    'gpt-4.1': [2, 0.5, 8], 'gpt-4.1-mini': [0.4, 0.1, 1.6],
    'gpt-4o': [2.5, 1.25, 10], 'gpt-4o-mini': [0.15, 0.075, 0.6],
    'chat-latest': [5, 0.5, 30],
    '': [30, 30, 180],
  },
  anthropic: {
    'claude-fable-5-2': [8, 8, 40], 'claude-opus-5-5': [4, 4, 20], 'claude-opus-5-6': [4, 4, 20],
    'claude-opus-': [5, 5, 25], 'claude-sonnet-5': [2, 2, 10], 'claude-sonnet-4': [3, 3, 15],
    'claude-haiku-5-5': [0.1, 0.1, 0.5], 'claude-haiku-4-5': [1, 1, 5],
    '': [10, 10, 50],
  },
  gemini: {
    'gemini-4-carbon': [4, 0.2, 20], 'gemini-4-argon': [4, 0.2, 20],
    'gemini-4-neon': [3, 0.15, 15], 'gemini-4-hydrogen': [1.5, 0.075, 7.5],
    'gemini-3.8-flash': [1.5, 0.15, 7.5], 'gemini-3.6-flash': [1.5, 0.15, 7.5],
    '': [4, 4, 24],
  },
};

function price(type, model, inputTokens) {
  let table = type, id = model, scale = 1;
  if (type === 'bedrock') {
    // AWS sets its own prices. Use Anthropic's list price plus the 10% that
    // regional routing can add; other Bedrock models use the fallback.
    table = 'anthropic';
    id = model.replace(/^.*anthropic\./, '');
    scale = 1.1;
  }
  const rows = PRICES[table];
  const best = Object.keys(rows).filter(k => id.startsWith(k)).sort((a, b) => b.length - a.length)[0];
  // Long prompts cost more for the whole request.
  if (id.startsWith('claude-haiku-5-5') && inputTokens > 100000) scale *= 5;
  if (table === 'openai' && inputTokens > 272000) scale *= 2;
  if (table === 'gemini' && best === '' && inputTokens > 200000) scale *= 2;
  return rows[best].map(n => n * scale);
}

/** One shape for the token counts each provider reports. */
export function readUsage(event) {
  const openai = event.response?.usage;
  if (openai) {
    const d = openai.input_tokens_details || {};
    const w = d.cache_write_tokens_details || {};
    return { input: openai.input_tokens, output: openai.output_tokens, cached: d.cached_tokens ?? 0,
      // Cache writes are part of input_tokens but cost 1.25x or 2.5x.
      extra: 0.25 * (w.ttl_30m_tokens ?? d.cache_write_tokens ?? 0) + 1.5 * (w.ttl_12h_tokens ?? 0) };
  }
  const gemini = event.usageMetadata;
  if (gemini) {
    return { input: gemini.promptTokenCount, cached: gemini.cachedContentTokenCount ?? 0,
      output: (gemini.candidatesTokenCount ?? 0) + (gemini.thoughtsTokenCount ?? 0) };
  }
  // Anthropic reports input first and cumulative output later; Oakai does not
  // ask it to cache.
  const claude = event.message?.usage ?? (event.type === 'message_delta' ? event.usage : null);
  if (claude) {
    return { ...(claude.input_tokens != null ? { input: claude.input_tokens } : {}),
      ...(claude.output_tokens != null ? { output: claude.output_tokens } : {}) };
  }
  return null;
}

/** Cost in micro-USD, or null when the usage is incomplete. */
export function chatCost(type, model, usage) {
  const { input, output, cached = 0, extra = 0 } = usage ?? {};
  if (![input, output, cached, extra].every(n => Number.isFinite(n) && n >= 0)) return null;
  const [full, read, out] = price(type, model, input);
  return Math.ceil((Math.max(0, input - cached) + extra) * full + cached * read + output * out);
}

/** An upper estimate taken before a chat is sent. */
export function chatReserve(type, model, { bytes, turns, images, maxTokens }) {
  return Math.max(1, chatCost(type, model,
    { input: Math.ceil(bytes / 3) + 64 * turns + 2500 * images, output: maxTokens }));
}

/** Reserves before each paid call and settles to the real cost afterwards.
 * A call that never reports its usage keeps its whole reservation. `update`
 * applies a change to all totals in one transaction. */
export function createLedger(update, caps) {
  const change = (provider, edit) => update(all => {
    const row = all[provider] ?? { microUSD: 0, calls: 0 };
    check(Number.isSafeInteger(row.microUSD) && row.microUSD >= 0, 'TEST_BUDGET');
    return { ...all, [provider]: edit(row) };
  });
  // `id` makes a settlement that may be delivered twice count once.
  const settle = async (provider, reserved, actual, id) => {
    if (!Number.isSafeInteger(actual) || actual < 0) return;
    // A reply must not fail because its bookkeeping did; the reservation stays.
    await change(provider, r => id && r.settled?.includes(id) ? r : { ...r,
      microUSD: Math.max(0, r.microUSD - reserved + actual),
      ...(id ? { settled: [...(r.settled ?? []), id].slice(-50) } : {}) })
      .catch(() => console.error('Spending could not be settled for ' + provider));
  };
  const reserve = async (provider, amount) => {
    check(Number.isSafeInteger(amount) && amount > 0 && caps[provider] > 0, 'TEST_POLICY');
    await change(provider, r => {
      check(r.microUSD + amount <= caps[provider], 'TEST_BUDGET');
      return { ...r, microUSD: r.microUSD + amount, calls: r.calls + 1 };
    });
    let settled = false;
    return async actual => {
      if (settled || !Number.isSafeInteger(actual) || actual < 0) return;
      settled = true;
      await settle(provider, amount, actual);
    };
  };
  return { reserve, settle };
}
