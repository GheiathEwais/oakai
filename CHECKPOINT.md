# Oakai checkpoint

Updated 2026-12-21 at 17:20 MST. Application commit a837d6d (0.2.0+2); its new chat journeys are verified on the Android emulator only, not yet in Chrome. This is the status ledger for the six project-plan steps. The development build works on the Android emulator and in Chrome. A production release remains unapproved. Engineering owns implementation and checks. The owner controls external credentials, device access and any spending or deployment changes.

| ID | State | Verified evidence | Remaining gate |
| --- | --- | --- | --- |
| 01 Access | Verified for development | One Firebase project, email/password authentication, private profiles and avatars, profile sync across Chrome, Android and Edge. Anonymous and second-user reads and writes denied on the tested paths. | Keep secrets out of Git and use separate production credential management before hosting. |
| 02 First working chat | Core flow verified | Android sent a real prompt to GPT-OSS 20B through LM Studio. Firestore held zero chats before opt-in and one chat with two messages after sync. Chrome reopened it, sent the second prompt and received the expected reply. Firestore held four ordered messages and Android showed each reply once. A second user could not read that thread. | Test interrupted remote streaming, lost connections, revoked provider keys and reconnect behavior on target hardware. |
| 03 Connections and agents | Partial | Bedrock, LM Studio, OpenAI, direct Anthropic and Gemini returned text in live adapter tests. A GGUF agent saved in Chrome with local time enabled appeared on Android and generated a reply there. A second user was denied access to the agent. With the model absent, Chrome displayed recovery instructions and opened AI settings. | Check key rotation for each provider, multiple accounts per provider, agent file permissions and further allowed tools. Agent references currently support three UTF-8 text or Markdown files totaling 24 KiB. |
| 04 Local inference | Verified on emulator and browser | Imported the same model on Android and web. Browser search, variant filtering and verified download from Hugging Face passed. Chrome generated a fresh reply and continued a branch offline with the runtime loaded. Zero Oakai chat API calls during local generation. The Android emulator imported the large file, generated text and reopened the local chat after APK upgrade. | Physical Android hardware, offline cold start, download resume, gated repositories, split models, further model formats and memory limits remain unverified or unsupported. |
| 05 Chat workflows | Partial | Search includes message content. Chrome found a branch using text unique to its follow-up. Branch and temporary replies worked on both platforms. Temporary messages were absent from history. Model picker, pin, rename, archive, delete, copy and regenerate are implemented. | Broader ChatGPT journeys include chat attachments, projects, sharing, personalization, appearance and advanced services. See the original project plan for scope. |
| 06 Release checks | Development build only | Flutter analysis, Android debug, web release with local runtime assets, browser bridge integrity and 10 Node tests passed. | No physical-phone, signed release, hosted service, iOS, production credential or full accessibility acceptance. |

## Evidence and limits

- The managed PC gateway and direct LAN paths now give separate error feedback in the APK (working tree). The development PC received HTTP 200 from both LM Studio model endpoints with the configured GPT-OSS 20B instance loaded. The prior emulator evidence does not establish that the installed phone works.
- 2026-12-21 16:35 MST, uncommitted working tree on e479bbd (0.2.0+2: LM Studio diagnostics, device default model, ratings, chat documents, voice, history search, theme, sharing). `flutter analyze` clean, `flutter test` 10/10, `npm --prefix server test` 10/10, gateway HTTP 200. These checks do not verify the new UI journeys.
- LM Studio APK failure: closed at 16:45 MST. The owner reported that LM Studio works from the installed APK and withdrew the issue. This rests on the owner's report, not independent evidence. Ruled out during triage: the Android cleartext policy, because the bundled `dart:io` does not enforce it. From the emulator with no `adb reverse`, the configured LAN LM Studio host answered with the expected 401 when no token was sent.
- Fixed (UI): on an empty chat and on wide layouts, the header controls rendered at mid-screen because an unbounded `Align` in the model pill stretched the row. Verified 16:41 MST on the emulator after the fix in `lib/chat.dart`. With the disposable test user signed in, the header controls sit at y 95–210 px on both the empty chat and with the keyboard open. Evidence: qa-fix-home.png and qa-fix-compose.png in the private .config/oakai folder.

- The old Gemini credential passed discovery but streaming timed out and the retry returned an error. After the owner replaced it, the configured gemini-4-hydrogen model passed discovery and returned the expected word via the live streaming adapter in 2.106 seconds on one request. The restarted gateway served the web app, returned HTTP 401 to anonymous API access, and returned zero owner connections for a signed-in temporary user.
- The local test used SmolLM2-135M-Instruct-Q4_K_M.gguf from [bartowski/SmolLM2-135M-Instruct-GGUF](https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF) at revision 09816acd5d99df7be770d85ea30822623dab342c. The 105454432-byte file matched SHA-256 `2e8040ceae7815abe0dcb3540b9995eaa1fa0d2ca9e797d0a635ae4433c68c2d`. The emulator initially crashed while copying the entire file into the picker response. Streaming bounded chunks fixed the crash. The test establishes execution. Assess answer quality separately.
- The local model generated answers about France and Spain on the Android emulator. After restarting the isolated emulator, the final APK reopened the saved local model. A Chrome-created agent ran the verified full prompt on Android. The small model named Paris correctly but conflated it with landmarks. Use this model to check functionality only.
- The 10 server tests cover Bedrock and cloud stream framing, errors, refusals and output limits. Run `npm --prefix server test` from the root. Build and recovery commands are in [README.md](README.md) and [HAND_OFF.md](HAND_OFF.md).

## End of test run

The final Firestore check found only the single four-message conversation that was explicitly synced. The agent and chat were deleted and both lookups returned HTTP 404. Both disposable Firebase accounts were deleted, their prior tokens each returned HTTP 401 at the gateway, and the private test credential file was removed. The isolated read-only emulator was closed. The local development gateway was left running. The test used no owner login. No new cloud tests or deployments are pending authorization in this session.

## Chat workflow check, Android emulator (17:12 MST, owner authorized AWS Bedrock)

The disposable test user added its own "QA Bedrock" connection through Settings → AI (us-east-1, cross-region on, `us.anthropic.claude-haiku-5-5`). Discovery listed the catalog. This session used two Bedrock generations, both short. Screenshots are qa-*.png in the private .config/oakai folder.

| Journey | Result |
| --- | --- |
| Gateway disconnected at launch | AI settings showed "PC gateway unavailable…" with Reconnect. Reconnecting after `adb reverse` synced connections. Verified. |
| Streaming chat via Bedrock | "Red, blue, and yellow." with Copy, Read aloud, Helpful, Not helpful, Share and More. Verified. |
| Document attachment | A 60-byte Markdown note was attached from Downloads, shown as a chip, and answered with the passphrase that appears only in the file. Verified. |
| Ratings | Toggle, snackbar, survives app upgrade. Fixed: the selected state was not announced to screen readers (`chatButton(selected:)`, regression test `test/chat_controls_test.dart`). Verified. |
| History search | Reply text and document content are both found, with All, Chats and Documents scopes. Fixed: the field did not take focus on open. Verified. |
| Appearance | Dark mode applies to the chat, settings and voice, and survives an upgrade. Verified. |
| Share | The Android share sheet receives the reply text. Verified. |
| Read aloud | A speech-privacy notice appears first. Google TTS played the reply (35,343 frames). Verified. Consent is held per app session by design. |
| Voice chat and dictation | Notice, then the runtime permission prompt. Fixed: a denial gave a generic message and now names the Settings path. Granted → "Listening…". Transcription not verified, because the emulator has no voice input. |
| Model pill | Fixed: names longer than 18 characters showed "Models". The pill now shows the model name without the Bedrock geography prefix and ellipsizes. Verified. |
| Local history after APK upgrade | Both chats, the attachment and the rating persisted. Verified. |

Not checked this round: the same journeys in a browser (web release rebuilt; gateway 200, anonymous API 401), sync of these chats, physical phone, archive/rename/branch regressions, and the 34 px action targets, which fall below the 48 dp accessibility guideline (follow-up for 06).

- Spend-tracking gap (17:55 MST): user-created connections that reuse the owner's Bedrock key bypass `reserveTest`, so the ledger file undercounts. Calls by the QA user are tallied in TASKS.md. Before hosting, a per-user spend cap is needed for all connections.

## Test accounts and private records (reviewed 16:45 MST)

Firebase Auth holds two accounts: the owner and one disposable test user, oakai05cb6e7ce104@example.com, created 2026-12-21 14:55 MST. That user has no Firestore documents and no Storage objects. It is currently signed in on the emulator. Its credential is in the private qa-mobbin-account.json, and `node qa-mobbin-auth.mjs delete`, run from the repository root, removes the account, its data and the credential file. The two test users from the morning run were already deleted, as recorded above. The private folder also holds `.env` (all provider fields set except KMS, AWS profile and HF repo/file), the Admin SDK file, the DPAPI provider key, the web config, the initial and profile-only rule snapshots, the SmolLM2 GGUF, Oakai.bundle (main at e479bbd), the Bedrock reservation counter (1 call, 3522 micro-USD reserved) and QA screenshots.
