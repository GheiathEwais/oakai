// Firebase entry. The gateway is loaded on first use because the Firebase CLI
// also imports this file during deployment, when no secrets are available.
import { onRequest } from 'firebase-functions/v2/https';
import { onTaskDispatched } from 'firebase-functions/v2/tasks';

const shared = { region: 'us-central1', secrets: ['OAKAI_SETTINGS'] };

// One instance keeps the one-chat-at-a-time rule exact and bounds hosting cost.
// Firebase reads each request (up to 32 MB) before our size and sign-in checks,
// so memory has to cover every request that can arrive at once.
export const gateway = onRequest(
  { ...shared, timeoutSeconds: 1800, maxInstances: 1, concurrency: 20, cpu: 1, memory: '2GiB', invoker: 'public' },
  async (req, res) => (await import('./app.mjs')).handle(req, res),
);

// Work after a response is not guaranteed to run, so the owner's voice time
// limit is enforced by its own task. Naming the invoker lets the gateway queue
// it and Cloud Tasks start it; retries continue past the five-minute limit.
export const watchlive = onTaskDispatched(
  { ...shared, timeoutSeconds: 540, maxInstances: 2, memory: '512MiB',
    invoker: '462855327103-compute@developer.gserviceaccount.com',
    retryConfig: { maxAttempts: 20, minBackoffSeconds: 1, maxBackoffSeconds: 30 } },
  async ({ data }) => (await import('./app.mjs')).watchLive(data),
);
