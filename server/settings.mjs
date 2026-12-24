// Private settings. On Firebase they arrive as one Secret Manager value; during
// development they come from the private folder on this computer.
import { readFileSync } from 'node:fs';
import { parseEnv } from 'node:util';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { check } from './check.mjs';

export const hosted = !!process.env.OAKAI_SETTINGS;
export const configDir = join(homedir(), '.config', 'oakai');
const managed = hosted ? JSON.parse(process.env.OAKAI_SETTINGS) : null;
export const env = managed ? managed.env : parseEnv(readFileSync(join(configDir, '.env'), 'utf8'));
check(env.FIREBASE_PROJECT_ID === 'oakai-app' && env.OAKAI_OWNER_UID, 'SETUP');

let key;
/** The 32-byte key that seals saved provider tokens. */
export function providerKey() {
  key ??= managed ? Buffer.from(managed.providerKey ?? '', 'base64') : readWindowsKey();
  check(key.length === 32, 'KEY_UNAVAILABLE');
  return key;
}
function readWindowsKey() {
  check(process.platform === 'win32', 'KEY_UNAVAILABLE');
  const script = '$ErrorActionPreference="Stop"; Add-Type -AssemblyName System.Security; ' +
    '$file=Join-Path $HOME ".config\\oakai\\provider-key.dpapi"; ' +
    '$data=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($file),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser); ' +
    '[Console]::OpenStandardOutput().Write($data,0,$data.Length)';
  return execFileSync(join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
    ['-NoProfile', '-NonInteractive', '-Command', script], { windowsHide: true, timeout: 12000, stdio: ['ignore', 'pipe', 'ignore'] });
}
