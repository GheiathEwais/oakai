import { check } from './check.mjs';

export const OVERRIDE_KINDS = ['image', 'speech', 'live', 'video'];

/** Applies a change to the saved tool overrides: an id sets one, null or ''
 * clears it, and a kind that is left out keeps its current value. */
export function mergeOverrides(current, change) {
  const next = { ...current };
  for (const kind of OVERRIDE_KINDS) {
    const id = change[kind];
    if (id === undefined) continue;
    if (id === null || id === '') { delete next[kind]; continue; }
    check(typeof id === 'string' && id.length <= 64, 'BAD_REQUEST');
    next[kind] = id;
  }
  return next;
}
