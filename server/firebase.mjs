import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { initializeApp, cert } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { check } from './check.mjs';
import { configDir, env, hosted } from './settings.mjs';

// Firebase gives hosted code its own identity, so no key file is needed there.
if (hosted) initializeApp({ projectId: env.FIREBASE_PROJECT_ID });
else {
  const account = JSON.parse(readFileSync(env.GOOGLE_APPLICATION_CREDENTIALS, 'utf8'));
  check(account.project_id === env.FIREBASE_PROJECT_ID, 'WRONG_PROJECT');
  initializeApp({ credential: cert(account), projectId: account.project_id });
}
export const db = getFirestore();

// The hosted and development servers share one ledger so the caps hold across
// both. Firestore rules keep it unreadable to apps.
const spending = db.collection('system').doc('spend');
function firstTotals() {
  // Hosting must never start counting again from zero.
  check(!hosted, 'TEST_BUDGET');
  const file = join(configDir, 'spend.json');
  return existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : {};
}
export const updateSpending = change => db.runTransaction(async t => {
  const now = (await t.get(spending)).data() ?? firstTotals();
  t.set(spending, change(now));
});
