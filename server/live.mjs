// OpenAI GPT-Live over WebRTC. Request and event shapes follow
// https://developers.openai.com/api/docs/guides/voice-webrtc and
// .../live-conversations (checked 2026-12-24).
import { check } from './check.mjs';

const VOICES = ['marin', 'cedar', 'alloy', 'ash', 'ballad', 'coral', 'echo', 'sage', 'shimmer', 'verse'];
export const LIVE_MODEL = /^gpt-live-[\d.]+(-|$)/;

// Voice time costs US$0.05 a minute. An owner-key session is limited to five
// minutes and also reserves US$0.05 for the backend model and web searches.
export const LIVE_SECONDS = 300;
const EXTRA = 50000;
const voiceCost = seconds => Math.ceil(seconds * 50000 / 60);
export const LIVE_RESERVE = voiceCost(LIVE_SECONDS) + EXTRA;
export const liveCost = seconds => voiceCost(seconds) + EXTRA;

export function liveRequest(model, { sdp, voice = 'cedar', search = false }) {
  check(typeof sdp === 'string' && sdp.trim().length > 100 && sdp.length <= 100000, 'BAD_REQUEST');
  check(VOICES.includes(voice) && typeof search === 'boolean', 'BAD_REQUEST');
  check(LIVE_MODEL.test(model), 'NO_TOOL');
  return {
    session: {
      model,
      speech_eagerness: 'medium',
      audio: { output: { voice } },
      delegation: {
        type: 'responses',
        responses: {
          parallel_tool_calls: false,
          model: 'gpt-6-luna',
          reasoning: { effort: 'medium' },
          ...(search ? { tools: [{ type: 'web_search' }] } : {}),
        },
      },
    },
    transport: { type: 'webrtc', sdp },
  };
}

export function readLiveSession(json) {
  const id = json?.session?.id, sdp = json?.transport?.sdp;
  check(typeof id === 'string' && id && typeof sdp === 'string' && sdp, 'PROVIDER');
  return { id, sdp };
}

/** Follows an owner-key session from the server so the time limit holds even
 * if the app never hangs up, and settles the ledger to the reported time.
 * If the final usage never arrives the full reservation stays counted.
 * Resolves to whether the session was seen to end. */
export function superviseLive({ id, headers, settle, seconds = LIVE_SECONDS, Socket = WebSocket }) {
  return new Promise(resolve => {
    let socket, closed = false, due = false;
    try {
      socket = new Socket(`wss://api.openai.com/v1/live/sessions/${encodeURIComponent(id)}/attach`, { headers });
    } catch { return resolve(false); }
    const hangUp = () => { try { socket.send('{"type":"session.close"}'); } catch { /* already closed */ } };
    // Before the socket opens send() throws, so the limit is applied on open too.
    const timer = setTimeout(() => { due = true; hangUp(); }, Math.max(0, seconds) * 1000);
    socket.addEventListener('open', () => { if (due) hangUp(); });
    socket.addEventListener('message', async ({ data }) => {
      let event;
      try { event = JSON.parse(data); } catch { return; }
      if (event.type !== 'session.closed' || closed) return;
      closed = true;
      const used = event.usage?.seconds;
      if (Number.isFinite(used) && used >= 0) await settle(liveCost(used));
      socket.close();
      resolve(true);
    });
    socket.addEventListener('close', () => { clearTimeout(timer); if (!closed) resolve(false); });
    socket.addEventListener('error', () => {});
  });
}
