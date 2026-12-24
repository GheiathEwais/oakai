# Oakai feature tracker

Updated 2026-12-24 12:00 MST. This is the task ledger for reaching parity with the ChatGPT iOS Mobbin export (screens 001–491; per-screen notes in [docs/](docs/)), with Settings → AI as Oakai's own addition. [CHECKPOINT.md](CHECKPOINT.md) holds the evidence log for the six project-plan steps, and [HAND_OFF.md](HAND_OFF.md) has resume instructions.

**Out of scope (owner decision, 2026-12-21):** subscription, plan comparison, pricing and billing screens (177–180, subscription management, billing-tied usage limits). **Out of scope (owner decision, 2026-12-24):** age and identity verification (010–011, 435–444). Video contribution consent (170) is still an open question.

**States:** READY → IN_PROGRESS → IMPLEMENTED → IN_VERIFICATION → VERIFIED, plus BLOCKED (with reason) and DEFERRED (with decision). VERIFIED requires on-screen evidence on Android, plus web where applicable, and passing checks. Writing the code alone is not enough.

**Strict completion:** 0 / 36 required tasks VERIFIED (A 21, B 5, C 10). Earlier versions said 31, which left out Group B. By state: 4 IN_VERIFICATION (A1–A3 and A10, verified on the Android emulator with web pending), 3 IMPLEMENTED (A12, A16, A17), 16 IN_PROGRESS (14 in Group A, B1 and B5), 3 READY (B2–B4), 10 in Group C approved by the owner on 12-24 (C8 READY; the others BLOCKED on the item in their row). Group D (remote coding) was approved the same day and is not scoped yet. Reference coverage in docs/: 64 partial and 82 missing of 146 journeys; none is signed off.

## Built so far

"Emulator" means seen working on the Android emulator. Nothing in this table has been accepted on a physical phone.

| Area | Working today | Checked |
| --- | --- | --- |
| Sign-in | Email and password log in, sign up, reset, log out | Emulator and Chrome, 12-21 |
| Reply length | 4,096 tokens by default for cloud and gateway models, adjustable per model up to its maximum; a note marks replies that were cut off. Direct LM Studio has no limit unless one is chosen | Real replies from all five providers and the emulator, 12-24 |
| Chat | Streaming Markdown, scrolling tables, code blocks, thinking blocks, waiting indicator, stop, retry, ratings, branch, temporary chat, find in chat | Emulator, except thinking blocks |
| Attachments | Camera, photos, PDF, text and Markdown | Emulator |
| Voice | Hands-free voice chat, dictation, read aloud with speed and pause, natural provider voices, OpenAI live voice | Hands-free opens and listens on the emulator; speech needs a phone; live voice held a spoken question and answer in Chrome and connected on the emulator, 12-24 |
| Images | Create and edit with OpenAI or Gemini, templates, styles, aspect ratios | Basic creation on the emulator; the new sheet is unchecked |
| Projects | Create, edit, delete with chats, instructions, chat list | Emulator, 12-24 (create, instructions, list, delete) |
| Library | Documents, notes with AI revision and undo, folders, grid and list | Emulator, 12-24, except folders |
| Sidebar | Library, Projects, Pinned, Recents, long-press preview and actions | Emulator, 12-24 |
| Personalization | Custom instructions, traits, feature toggles | Instructions on the emulator, 12-24 |
| AI setup | Cloud providers, local models, voice and images, agents | Emulator, 12-24 |
| Local models | LM Studio list, load, unload, search and download; Hugging Face GGUF downloads that continue when the app closes | Listing against a real LM Studio and a download that survived a force-stopped process, 12-24. Load, unload and LM Studio downloads are untested live |
| Sync | All chats save to the account by default, including local-model chats. AI setup › Local models has a switch to keep new local chats on the device | Owner decision 12-24 |

## Known problems, not fixed yet

Fixed 12-24: the 1,024-token reply cap, chats that never settled to their real cost, Bedrock connections missing from the ledger, and OpenAI GPT-4 models failing on a reasoning setting they reject.

1. A chat that is stopped or loses its connection keeps its full spending reservation, because the provider never reports its usage.
2. The reply length setting is stored on each device and does not sync. On-device GGUF models stay at 512 tokens, because their context is 2,048.
3. Live voice counts a fixed US$0.05 per session for its backend model, which is usually more than the real cost.
4. Create image edits the latest picture in the chat even when a new one is wanted. Retrying loses the aspect ratio and style.
5. Any "bad request" in a chat with a photo is reported as "can't read images" and blocks photos for that model until restart.
6. Bedrock image generation is unreachable code: finish it or remove it.
7. Thinking is not requested from Gemini and is ignored from Bedrock.
8. A maximum-size agent plus full personal and project instructions exceeds the gateway's 34,000-character limit.
9. OpenAI's gpt-4o-mini-tts, the current speech pick, retires 2027-01-06. Another listed model is picked automatically, but that is untested.

## Group A — app-only, buildable with current providers

| ID | Task | Screens | State | Acceptance | Evidence |
| --- | --- | --- | --- | --- | --- |
| A1 | Find in chat: match bar, count, highlight, next and previous | 047–048 | IN_VERIFICATION | Case-insensitive matches highlighted in user and assistant text. Count and position shown. Next and previous scroll to each match. Empty and no-match states shown. Closing clears highlights. | Android verified 17:33: pill replaces header and the composer hides; "2 of 2" starts at the latest match; previous gives "1 of 2"; Markdown and user-bubble highlights; "No results"; scrolls into a 60-line reply and back to the first turn; close restores the header and composer. Screenshots qa-find-*.png. Unit tests test/find_in_chat_test.dart (6). Web pending. Note 12-24: only the current match is tinted, not every match. |
| A2 | Photos and camera in the composer; ask about an image | 053–065 | IN_VERIFICATION | Camera and gallery with permission and denial states. Thumbnail preview and removal. The image reaches a vision-capable model through the gateway and the model answers about it. Non-vision models block sending with a clear reason. Full-screen viewer. | Android 17:52: Camera and Photos rows (053 style), system photo picker, 1568 px on-device downscale, composer thumbnail with ✕ (061), full-screen pinch-zoom viewer, remove. Gateway: validates up to 4 images per turn and 16 per chat, with type checked against the bytes; adapters for OpenAI, Anthropic, Gemini, Bedrock and LM Studio; vision rejection reported as NO_VISION. Tests: server images.test.mjs (3), test/chat_images_test.dart (3). Live 18:04 (gateway restarted with owner approval): Bedrock Haiku correctly listed the three suggestion lines in a screenshot. Camera capture via the system camera (Retake/Done) reached the composer. The photo survived an APK upgrade. Pending: web, and a live NO_VISION case. Photos stay on the device; syncing them is a follow-up. 12-24: recovery after a rejected photo (added 12-23) has no device check. |
| A3 | PDF and more document types: extraction, preview, citations | 066–070, 044–046 | IN_VERIFICATION | PDF text extracted on device with size limits. Preview sheet. Unsupported or scanned files explained. The model answers from the PDF. | Android 18:17: PDF, text and Markdown picker; PDFs up to 20 MB read on device with pdfrx 3.8.1 (PDFium; wasm bundled for web), text marked [Page N], 64 KB of document text per message; longer PDFs are cut with a note to both the user and the model. Composer and sent-message cards match 068–069 (type badge, two-line name, ✕). Tapping a card opens the exact text sent, with the page count. Errors for scanned (no text layer), password-protected, non-PDF and oversized files. Live: Bedrock Haiku answered "teal-falcon-77, on page 2" from a 2-page PDF; scanned-PDF notice shown. Tests: test/pdf_text_test.dart (5). Pending: web, and password-protected and long-PDF cases on a device. Citation chips and the Sources button (070) moved to A18, since they need the model to return structured citations. |
| A4 | Read-aloud controls: pause, resume, seek, speed | 026–029 | IN_PROGRESS | Playback bar with pause and resume, progress, ±10 s or sentence seek, and speed. Stops on navigation. | Built: playback bar, pause, resume (device-voice resume fixed 12-23), speed, ±10 s for provider voices. Not met: no position or seek for the device voice; a speed change there applies from the next passage. Not run on a phone. |
| A5 | Voice and language settings | 162–166 | IN_PROGRESS | Lists the device's real voices and languages. The choice persists and applies to read aloud and dictation. | Built: voices listed, saved and used for read aloud. Not met: no language choice, and listening ignores the chosen voice language. Not run on a phone. |
| A6 | Voice session summary and feedback | 167–169, 171 | IN_PROGRESS | Ending a voice session shows elapsed time and an optional rating. Spoken turns are marked in the chat. | Built: hands-free conversation, summary with elapsed time, screen stays on (seen on the emulator 12-24). Not met: no rating; spoken turns are not marked in the chat. Speech untested: the emulator has no microphone input. |
| A7 | Projects (personal): create, icon and color, rename, delete | 200–212, 248–254, 263 | IN_PROGRESS | Project index with empty and search states. Create with validation, choose an icon and color, pin, rename and delete with confirmation. Persists locally, and through sync when opted in. | Android 12-24: empty state, create, edit form, correct chat count, delete with its chats (qa-24-project*.png). Rules deployed 12-24. Not met: search, pin and colour; saving an edit not yet checked; no offline create. |
| A8 | Project chats, sources and instructions | 205–207, 217–239, 255–257 | IN_PROGRESS | New chat inside a project uses the project instructions and sources. Sources tab: add file, text or library item, and remove. Chats and Sources tabs. | Android 12-24: a project chat followed the project instructions and is listed in the project. Not met: "Add" source is a placeholder and sources never reach the model; no Chats and Sources tabs. |
| A9 | Project-only memory scope | 213–216 | IN_PROGRESS | Project chats use only project context when project-only is selected. Verified with two chats in different projects. | Not met: only the shared project instructions exist. No project-only option and no two-project check. |
| A10 | Library notes editor with AI revisions | 191–194 | IN_VERIFICATION | Create, edit, undo and redo a note. Ask the selected model for a revision and accept or reject the proposed change. | Android 12-24: created a note, undid and redid typing, accepted an AI revision, undid and redid it, saved and saw it in the Library. Tests: test/note_history_test.dart, test/library_test.dart. Pending: web, and a revision with an on-device model. |
| A11 | Library folders and grid/list layouts | 186–190, 195–199 | IN_PROGRESS | Folder create with validation, move items, grid and list toggle that keeps the filter, type and date shown. | Android 12-24: list view (its crash is fixed), grid and notes. Tests cover folder contents. Not met: moving documents, dates, a filter, and messages for blank or duplicate folder names. |
| A12 | Personalization: style and traits | 445–447 | IMPLEMENTED | Style, warmth, enthusiasm, structure and emoji preferences persist and change a new chat's system instructions. | Four sliders save with the custom instructions and are added to every non-temporary text chat. Pending: check their effect on a reply. Live voice does not use them. |
| A13 | Custom instructions and memory controls | 448–450 | IN_PROGRESS | About-you and response instructions apply to every chat. Saved memories can be listed, deleted and turned off. Temporary chat ignores them. | Android 12-24: response instructions saved, reloaded and followed in a new chat. Not met: no saved memories to list, delete or turn off; live voice ignores instructions. |
| A14 | Per-feature personalization toggles | 451–453 | IN_PROGRESS | Toggles for search, canvas and voice that hide or disable those features, persisted. | Toggles save. Voice also stops auto-read (fixed 12-24). Not met: Search only controls live voice until B3 exists. |
| A15 | Settings gaps: language, haptics, help, version | 424–427 | IN_PROGRESS | App language selector (where localized), haptics toggle, help and policy links, app version and build. | Version shown. Not met: build number, language selector, haptics toggle, help and policy pages. |
| A16 | Profile photo crop and framing | 431–434 | IMPLEMENTED | Crop and zoom before saving, on Android and web. | Crop dialog with pan, zoom and a circular mask. Pending: Android and web checks. The edges of non-square photos cannot be reached. |
| A17 | Archive view polish: read-only chat, unarchive | 457–462 | IMPLEMENTED | Dated list, search, read-only reader, restore with confirmation, restored entry returns to the sidebar. | Dated list, search, read-only reader and restore. Pending: device check. The reader leaves out attachments. |
| A18 | Message details: created time, earlier answer variants, document citations | 024–025, 030–033, 070 | IN_PROGRESS | Response options show the time. Regenerated answers keep earlier variants, browsable with ‹ 1/2 ›. Document answers show filename citation chips and a Sources button (070). | Not met: Details sheet only. No created time, answer variants, citation chips or Sources button. |
| A19 | Sidebar and search completion | 181–182, 185, 417–423 | IN_PROGRESS | Pinned section, conversation long-press preview, project results in search, empty states. | Android 12-24: pinned section, long-press preview, and pin, rename, archive and delete from it. Not met: project results in search. |
| A20 | Motion and visual polish | all | IN_PROGRESS | Sheet, drawer and route transitions, composer growth, streaming fade, voice orb, haptics, side-by-side comparison with references on the handset, light and dark. | Built: Settings and drawer transitions, voice orb, haptics. Not met: streaming fade, composer growth, one transition style, side-by-side comparison with the references. |
| A21 | Accessibility pass | all | IN_PROGRESS | 48 dp touch targets where the layout allows, semantics labels and states, text scaling to 200 %, contrast in both themes. | Built: labels on most controls; 200 % text tested on the LM Studio, downloads and voice screens; Markdown contrast measured in both themes. Not met: 30–40 dp buttons remain, and other screens are untested at 200 %. |

## Group B — provider capabilities (keys now set up for OpenAI, Gemini, Anthropic and Bedrock)

The gateway classifies each provider's live model list by capability (server/catalog.mjs) and picks a model per task from the documented recommendations. **Updated 2026-12-21 20:30:** Tools now ONLY come from the same provider type as the current chat connection—no silent fallback to other providers. If you're chatting with Anthropic and ask for an image, you get a clear error (Anthropic has no image API) instead of silently using Gemini. Users can set explicit overrides per capability in Settings > AI > Tools to always use a specific connection regardless of which provider the chat uses.

**Provider capabilities (from their official docs):**
- **OpenAI:** Chat, vision, images (gpt-image-*), speech (gpt-4o-mini-tts, retiring 2027-01-06), transcription (gpt-transcribe), live voice (gpt-live-*)
- **Gemini:** Chat, vision, images (Nano Banana 2.1), speech (3.8 Flash TTS), live voice (3.8 Live), video (Omni 1.2 Flash), music (Lyria 3.5)
- **Anthropic:** Chat and vision only—no image generation, speech, live voice, or video APIs. Web search via server tool.
- **Bedrock us-east-1:** Chat, vision; Stability image-editing tools and Nova Sonic (bidirectional, likely needs IAM); text-to-image and video are us-west-2 only and video needs S3.

Current picks: OpenAI image gpt-image-2.6-flare, speech gpt-4o-mini-tts, transcription gpt-transcribe, live gpt-live-*; Gemini image gemini-nano-banana-2.1, speech gemini-3.8-flash-tts, live gemini-3.8-live, video gemini-omni-1.2-flash, music lyria-3.5.

| ID | Task | Screens | State | Needs |
| --- | --- | --- | --- | --- |
| B1 | Image generation, styles and gallery | 072–076, 183–184 | IN_PROGRESS | Done: creation and editing with OpenAI and Gemini, automatic routing, viewer, templates, three styles, three aspect ratios. Pending: device check of the new sheet, images hub (183–184), a way to start a fresh image in the same chat, web check. |
| B2 | Image editing: comment, resize, remove area, sketch, stickers | 077–118 | READY | Not blocked: editing models already work through B1. To build: comments, resize, brush mask, sketch and stickers, plus a mask field on the gateway. |
| B3 | Web search with inline sources | 140–146 | READY | Not blocked: OpenAI, Anthropic and Gemini offer search and the catalog detects it. To build: send the tool, read citations, show sources, count search cost. Bedrock and local models would need a separate search API. |
| B4 | Deep research: plan, progress, report, export | 120–139 | READY | Start after B3. Needs a job runner in the gateway and a spending limit from the owner. |
| B5 | Natural voices and real-time voice | 156–161 | IN_PROGRESS | Done: natural speech for OpenAI and Gemini. Live voice (OpenAI GPT-Live) repaired 12-24 against the current docs: request, events, hang-up, Search setting, and a five-minute limit with US$0.30 reserved on owner keys. A real session worked in Chrome on 12-24. Pending: phone checks of live voice and natural Read aloud, saving the live transcript, Gemini Live. |

## Group C — approved by the owner 2026-12-24

| ID | Task | Screens | State | Needs |
| --- | --- | --- | --- | --- |
| C1 | Shareable chat links with preview and revocation | 036–041 | BLOCKED | Hosting online, then access rules |
| C2 | Shared projects: invites, roles, link access | 240–250 | BLOCKED | Hosting online. Invite links need no email service; emailed invites would |
| C3 | Scheduled tasks and notifications | 265–284 | BLOCKED | Hosting online, Firebase Cloud Messaging, and a monthly limit for scheduled AI replies |
| C4 | Connected apps directory and consent | 285–312 | BLOCKED | Owner picks the services; each needs its own OAuth registration |
| C5 | Public agent directory | 313–330 | BLOCKED | Owner decides who may publish and who reviews |
| C6 | Security: MFA, passkeys, device approval, email codes | 005, 008–009, 454–456, 482, 487–488 | BLOCKED | Identity Platform upgrade; email codes also need an email sender and SMS is paid |
| C7 | Bug reporting with screenshot consent | 258–262, 474–479 | BLOCKED | Owner picks where reports go (default: a private Firestore collection) |
| C8 | Android home-screen widgets | 491 | READY | Nothing external |
| C9 | Onboarding extras: biometrics, notifications, intros | 012–015 | BLOCKED | Biometrics need nothing; notifications follow C3 |
| C10 | Additional sign-in providers | 001–004, 481 | BLOCKED | Google: enable the provider and register the signing fingerprint. Apple: paid developer membership |

## Group D — approved 2026-12-24, not scoped: remote coding against a desktop (331–416, about 85 screens)

Not started. This is essentially a separate product: desktop pairing, a job runner, diffs and approvals. It will be scoped with the owner after Groups A–C.

## Log

- 2026-12-21: Tracker created from the docs/ coverage review. Started A1.
- 2026-12-21 17:40: A1 implemented and verified on Android (web pending). Fixed along the way: (1) replies written one item per line were joined into one paragraph; soft line breaks are now kept. (2) Reopening a chat landed at the top, because the unkeyed drawer Stack rebuilt the chat pane each time the drawer closed; the stack children are now keyed and the jump to the end retries until layout settles. Bedrock usage this session: 3 short generations. Next: A2.
- 2026-12-21 17:55: A2 implemented. Found that the test user's own Bedrock connection uses the owner's key but skips the owner spend ledger (bedrock-reservations.json only guards the preconfigured owner connection), so test calls are tallied manually: 3 so far, each well under US$0.01. The spend estimate now counts images at a fixed 13,000 micro-USD each instead of as text.
- 2026-12-21 18:07: A2 verified on Android. Fixed: list numbers and bullets were nearly invisible in dark mode. Bedrock QA calls: 5.
- 2026-12-21 19:15: Dynamic model catalogs and media tools (owner request). Research used the four provider docs MCP servers in .mcp.json. Added an owner-key spend ledger (cloud-reservations.json, US$1 combined cap for OpenAI, Anthropic and Gemini): any connection reusing an owner key reserves first and settles to reported usage. Spend so far: US$0.113 across 3 images (OpenAI medium measured at US$0.044, Gemini US$0.034 each) and 2 short speech clips. The connection's pinned model id now only sets the default-enabled chat model.
- 2026-12-21 18:22: A3 implemented and checked on Android. Added pdfrx (MIT, PDFium; the Android build downloads PDFium binaries). The document text limit per message went from 24 KB to 64 KB; agent reference files stay at 24 KB because they sync to Firestore. Bedrock QA calls: 6. Next: A4.
- 2026-12-22: Critical bug fixes: instructions routing (custom/project instructions now reach all providers), Firestore rules (projects, personalization, projectId on chats), project navigation flow, composer button color, voice settings wiring.
- 2026-12-22: Parallel agent build session. Implemented A4–A6 (voice controls, device voices, session summary), A10 (notes editor with AI revisions), A12 (personality traits), A14 (feature toggles), A16 (photo crop), A17 (archive view), A18 (message details), A19 (sidebar polish with long-press preview), A20 (motion with transitions and haptics), A21 (accessibility with Semantics wrappers). A11 (library folders) in progress.
- 2026-12-23: Recovered agent work after restart. Committed voice features, notes editor, folder scaffolding. Tests pass (28/28).
- 2026-12-23: Correction. Entries for 2026-12-22 marked A4–A9, A13–A15 and A18–A21 as IMPLEMENTED although parts of their acceptance were missing. They are back to IN_PROGRESS with the gaps named.
- 2026-12-23: Owner feedback from the phone. Fixed in code: waiting indicator; a photo rejected by a model no longer breaks the rest of the chat; LM Studio's own error text is shown; local-model chats save to the account by default (switch in AI setup); one Markdown style with scrolling tables, code colours and measured contrast in both themes; AI setup reorganised into cloud, local, voice and images, and agents; Models, Local models, Voice and Archived removed from the sidebar. In progress: LM Studio model management, background downloads, hands-free voice.
- 2026-12-24 morning: Merged hands-free voice (5efdcc7); the downloads and LM Studio branches were merged 12-23. All three are fully contained in main.
- 2026-12-24 11:05: Review and repair. The session note claiming that the rules were deployed and an APK built earlier today was wrong; the live rules still dated from 12-20. Fixed: voice tests that no longer compiled, project saving, counts and deletion, Library list crash and folder contents, notes undo, note revision with on-device models, live voice, tool overrides that could not be cleared or were erased, phone sidebar actions, auto-read with Voice off, an endless spinner in Custom instructions. The owner approved the Firestore rules after seeing the difference; deployed 10:46 and read back identical. Nine access checks passed, including another user's data and signed-out access. Tests: 96 app and 24 server. New debug APK and web build. Emulator results are in CHECKPOINT.md. Bedrock QA calls: 9. No owner-key cloud spend.
- 2026-12-24: Owner decisions: local-model chats sync by default; main is pushed to GitHub.
- 2026-12-24 12:00: Owner decisions: the finished app must not depend on the owner's computer (Firebase or Vercel); the ten Group C features and Group D are approved; no age or identity checks. Firebase was chosen because its functions can run 60 minutes (Vercel's free plan stops at 5) and sign-in and data are already there. The gateway now also runs as a Firebase function and was tested through that entry point on this computer. It is **not deployed**. Steps are in server/README.md.
