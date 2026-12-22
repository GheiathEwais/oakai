# Oakai handoff

Updated 2026-12-21 at 17:20 MST (commit a837d6d, pushed). Open this checkout in VS Code and use [CHECKPOINT.md](CHECKPOINT.md) as the status ledger for the six acceptance steps in the owner's project plan. The local planning documents are reference material and stay outside the public repository. Setup, GitHub access and Firebase are active.

## Resume here

**Trackers.** [TASKS.md](TASKS.md) is the feature tracker: what is built, plus Groups A–D of remaining work with IDs, states and acceptance. [CHECKPOINT.md](CHECKPOINT.md) is the evidence log for the six plan steps. Update both when a task changes state. As of 18:22 MST the owner is setting up an image model and web search for Group B. A1–A3 (find in chat, photos, PDFs) are verified on Android with web pending. At 19:15 the gateway gained dynamic per-capability model selection and /api/image and /api/speech (see TASKS.md Group B); owner-key spend is tracked in the private cloud-reservations.json (US$0.113 of US$1). Provider docs are reachable through the MCP servers in .mcp.json; in a session where they are not loaded, a small HTTP MCP client works. Next: real-time voice, the image gallery, then A4. The Bedrock QA tally is 6 calls, since the test user's connection skips the spend ledger.

**December 21 afternoon.** The owner withdrew the earlier report of a failed LM Studio send from the installed APK because LM Studio now works. The owner approved two additional short local emulator prompts only. Keep the PC gateway private. Compare the rebuilt mobile screens against 016, 018–021, 182, 420–421 and 424 before claiming visual parity.

**16:35 MST update.** See the dated ledger entries in [CHECKPOINT.md](CHECKPOINT.md). The cleartext policy was ruled out, the emulator reaches the LAN LM Studio host directly, and the mid-screen header bug is fixed. The working tree (0.2.0+2) is not committed. Both approved emulator prompts are still unused. The header fix is verified on the emulator with the disposable test user signed in; see the CHECKPOINT test-accounts section. At 17:12 the new journeys were checked on the emulator with Bedrock; see the CHECKPOINT table. Next: repeat them in Chrome, then commit once the owner approves. The test user's local chats, the QA Bedrock connection and /sdcard/Download/oakai-qa-note.md remain on the emulator.

1. Check the working tree and compare main with [GheiathEwais/oakai](https://github.com/GheiathEwais/oakai). Use the GheiathEwais GitHub identity. Keep the existing Android and web registrations.
2. Follow [README.md](README.md) for the two builds and [server setup](server/README.md) for private configuration. On a configured machine first check http://localhost:7357. If the server is stopped, run `npm --prefix server start` in the repository root. Rebuild the web release after source edits. Repeat `adb reverse tcp:7357 tcp:7357` when reconnecting an Android development device.
3. The next hardware gate is a physical Android device. Use it to check memory use, import, model loading, stop, and offline generation. Test interrupted transfers and network loss separately. The desktop emulator establishes functionality only. Keep the offline browser check scoped to an already loaded app and runtime.
4. Continue with the outstanding checks in the ledger. Prioritize failed connection recovery, actual file and tool permission tests, and safe transfer resume. Preserve new local conversations as device-only until explicit opt-in.

## Last verified run

The code at de139a9 passed both builds. The gateway was running at http://localhost:7357 after reloading the replacement Gemini key. No previous test accounts or emulator session should be reused. The last recorded test outcomes and cleanup are in the ledger. On the development PC the private .config/oakai folder under the user profile contains qa-oakai-agent.png and qa-oakai-synced.png as local visual evidence.

## Current implementation

- One Firebase project, oakai-app, supports email/password sign-in, private profiles and avatars, per-user chats, agents and preferences. Android uses app.oakai.android. Only the configured owner UID sees development connections from the private environment. Other users manage their own connections. Cloud keys are encrypted on the local Windows gateway with a user-bound DPAPI key. Preserve the key.
- The gateway runs Node.js ES modules. It reads the private environment on startup. The replacement Gemini key passed a live check and the gateway was restarted. User credentials, the Admin SDK file, client Firebase configuration, downloaded weights, test fixtures and Mobbin exports stay out of version control.
- The Android picker uses an app-owned channel and streams 256 KiB chunks on a worker. The previous whole-file picker crashed while importing the 105 MB model. Retain this regression test. GGUF files use native app storage on Android and browser origin-private storage on the web. Matching model bytes under the same user reconnect a saved agent or opted-in chat on another device. No weights are transferred by sync.
- Direct LM Studio connections use the account, normalized origin and connection name to match devices. Configure the same name and server on each device with a local token. The owner's private connection uses the loopback gateway. The tested LAN endpoint is unencrypted and was explicitly trusted by the owner.
- Temporary chats remain in memory only within Oakai. The chosen provider still receives their content. Saved agents and their reference files sync independently. Local branches require their own sync decision. Missing configured models require explicit repair or selection.

## Authorization and recovery

The owner authorized GitHub sync, two direct LM Studio test prompts, and GGUF tests. The two LM Studio prompts have been used. The development limits are US$1 for the approved Bedrock profile and a separate combined US$1 for OpenAI, Anthropic and Gemini. The initial Gemini attempt, its retry and the one new-key prompt have all been used. Actual charges were not retrieved. Obtain authorization for further paid probes or additional LM Studio prompts. Do not deploy publicly or enable new services without approval.

The last checkpoint before these fixes is 46422cd. For comparison, open that revision in a separate worktree and regenerate the ignored configuration. That revision contains the Android large-file picker issue. Do not use it to import large models. Preserve current access rules and user data. There is no deployed release to roll back.
