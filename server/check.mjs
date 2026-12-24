export function check(ok, code = 'INVALID_INPUT') {
  if (!ok) throw Object.assign(new Error(code), { code });
}
