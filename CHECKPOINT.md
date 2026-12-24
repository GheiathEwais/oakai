# Oakai checkpoint

Updated 2026-12-24 at 11:30 MST (0.2.0+2). This is the evidence ledger for the six project-plan steps; [TASKS.md](TASKS.md) tracks features. The development build works on the Android emulator. In Chrome, the current build passed sign-in, sync, one chat and live voice; other web journeys were last checked 12-21. A production release remains unapproved. Engineering owns implementation and checks. The owner controls external credentials, device access and any spending or deployment changes.

| ID | State | Verified evidence | Remaining gate |
| --- | --- | --- | --- |
| 01 Access | Verified for development | One Firebase project, email/password sign-in, private profiles, sync across Chrome, Android and Edge. Rules deployed 12-24 10:46 and read back identical to the repository; nine access checks passed, including another user's data, wrong types and signed-out access. | Separate production credentials. A per-user spending limit. |
| 02 First working chat | Core flow verified 12-21 | Android and Chrome shared one synced conversation, each reply appeared once, and a second user could not read it. Bedrock streaming checked again on Android 12-24. | Interrupted streaming, lost connection, revoked key and reconnect. Repeat the cross-device check on the current build. |
| 03 Connections and agents | Partial | All five provider types returned text (12-21). Agents synced across devices and were denied to a second user. LM Studio management lists real models (12-24). | Key rotation per provider, two accounts on one provider, agent file permissions, a denied-tool test. LM Studio load, unload and download against a real server. The only agent tool is local time. |
| 04 Local inference | Verified on emulator and browser | Import, verified download and offline replies on Android and Chrome (12-21). A Hugging Face download finished after the app process was killed, and the model then replied (12-24). | Physical Android hardware, offline cold start, network loss during a download, gated and split models, memory limits. |
| 05 Chat workflows | Partial | See the 12-24 table below and TASKS.md. | 0 of 36 tracked tasks are fully verified. Web checks, voice on a phone, and the missing features in TASKS.md. |
| 06 Release checks | Development build only | 99 app tests and 29 server tests pass; the analyzer reports no errors or warnings (11 info notes). Debug APK and web release built 12-24. | Release signing, hosting with HTTPS, production key storage, account deletion, automated checks, accessibility, physical-phone and iOS acceptance. |

## Check of the current build, Android emulator (2026-12-24, 10:47–11:02 MST)

Disposable test user, Bedrock Haiku, dark theme unless noted. Screenshots are qa-24-*.png in the private .config/oakai folder.

| Journey | Result |
| --- | --- |
| Projects | Created with instructions; a chat inside it followed them; the index showed one chat; deletion named and removed that chat. Verified. |
| Sidebar | Long-press preview, chat actions and Pinned. Verified. |
| Library and notes | List view shows notes and documents. Undo and redo of typing and of an accepted AI revision. Saved note listed. Verified. |
| Custom instructions | Saved, reloaded and followed in a new chat. Verified. |
| Waiting indicator and tables | Shown while waiting; a wide table scrolls and is readable in dark and light. Verified. |
| AI setup | Hub and local-model pages. Verified. |
| LM Studio manager | Listed 15 models from a real server. Nothing was loaded, unloaded or downloaded there. |
| Background download | A 97 MiB model finished after the app process was killed, and it generated a reply. Verified. |
| Hands-free voice | Opens, listens, keeps the screen on, releases it on exit. Speech not tested: no microphone input on the emulator. |

## Reply limits, spending and live voice (2026-12-24, 11:10–11:30 MST)

| Check | Result |
| --- | --- |
| Reply limit through the gateway | OpenAI, Anthropic, Gemini and Bedrock each answered at the default. At 700 tokens OpenAI returned a cut-off reply marked as limited; the other three used the limit on thinking and returned the clear limit error. gpt-6-luna wrote 10,832 characters at the default. Direct adapter check on LM Studio: the limit is reported. |
| Reply length setting | Emulator: chosen for chat-latest, kept after a force-stop, applied to the next reply (cost matched 1,024 tokens), note shown under the reply (qa-24-cut.png). |
| Real cost | A one-word reply counted US$0.000004–0.0006 instead of US$0.041. |
| Live voice, Android | Connected, reached Listening, ended and settled. No speech: the emulator has no microphone input. |
| Live voice, Chrome | A recorded question ("What is the capital of France?") was heard and answered "Paris"; ready in 5 seconds after the network wait was cut from 10 to 2 seconds. The transcript joining fix made afterwards is covered by a test only. |
| Web app | Sign-in, synced chats and a chat-latest reply with a table, with no console errors. |

Not checked: other web journeys, a physical phone, natural Read aloud, the image sheet, a rejected photo, photo crop, archive reader, folders on screen, and saving an edited project.

## Earlier evidence and limits (2026-12-21)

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

## Test accounts and private records (reviewed 2026-12-21 16:45 MST)

Firebase Auth holds two accounts: the owner and one disposable test user, oakai05cb6e7ce104@example.com, created 2026-12-21 14:55 MST. That user has no Firestore documents and no Storage objects. It is currently signed in on the emulator. Its credential is in the private qa-mobbin-account.json, and `node qa-mobbin-auth.mjs delete`, run from the repository root, removes the account, its data and the credential file. The two test users from the morning run were already deleted, as recorded above. The private folder also holds `.env` (all provider fields set except KMS, AWS profile and HF repo/file), the Admin SDK file, the DPAPI provider key, the web config, the initial and profile-only rule snapshots, the SmolLM2 GGUF, Oakai.bundle (main at e479bbd), the Bedrock reservation counter (1 call, 3522 micro-USD reserved) and QA screenshots.

Update 2026-12-24: the same test user now has a Firestore personalization document, synced test chats and the "QA Bedrock" connection. The emulator also holds one 97 MiB test model and a "QA note". The test LM Studio connection, the test project and the test instructions were removed. The rules that were live before the 12-24 deployment are saved as live-firestore-before-2026-12-24.rules in the private folder.
