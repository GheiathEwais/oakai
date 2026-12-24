// Prints the hosted settings for Secret Manager and makes sure the shared
// ledger exists. Pipe the output straight into the Firebase CLI; never save it:
//   node hosting-settings.mjs | npx firebase-tools functions:secrets:set OAKAI_SETTINGS --data-file -
import { env, hosted, providerKey } from './settings.mjs';
import { check } from './check.mjs';
import { updateSpending } from './firebase.mjs';

check(!hosted && !process.stdout.isTTY, 'PIPE_THE_OUTPUT');
const names = ['FIREBASE_PROJECT_ID', 'OAKAI_OWNER_UID', 'AWS_REGION', 'AWS_BEARER_TOKEN_BEDROCK', 'BEDROCK_MODEL_ID',
  'BEDROCK_ALLOW_CROSS_REGION', 'OAKAI_APPROVED_PROFILE', 'OPENAI_API_KEY', 'OPENAI_PROJECT_ID', 'OPENAI_MODEL_ID',
  'ANTHROPIC_API_KEY', 'ANTHROPIC_MODEL_ID', 'GEMINI_API_KEY', 'GEMINI_MODEL_ID'];
await updateSpending(now => now);
process.stdout.write(JSON.stringify({
  env: Object.fromEntries(names.filter(n => env[n]).map(n => [n, env[n]])),
  providerKey: providerKey().toString('base64'),
}));
