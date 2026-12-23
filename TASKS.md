# Oakai feature tracker

Updated 2026-12-21 19:15 MST. This is the task ledger for reaching parity with the ChatGPT iOS Mobbin export (screens 001–491; per-screen notes in [docs/](docs/)), with Settings → AI as Oakai's own addition. [CHECKPOINT.md](CHECKPOINT.md) holds the evidence log for the six project-plan steps, and [HAND_OFF.md](HAND_OFF.md) has resume instructions.

**Out of scope (owner decision, 2026-12-21):** subscription, plan comparison, pricing and billing screens (177–180, subscription management, billing-tied usage limits). **Proposed out of scope, awaiting the owner:** age and identity verification (010–011, 435–444) and video contribution consent (170).

**States:** READY → IN_PROGRESS → IMPLEMENTED → IN_VERIFICATION → VERIFIED, plus BLOCKED (with reason) and DEFERRED (with decision). VERIFIED requires on-screen evidence on Android, plus web where applicable, and passing checks. Writing the code alone is not enough.

**Strict completion:** 0 / 31 required tasks VERIFIED (A1–A3 in verification; A10, A12 and A16 implemented but not run on a device; the rest of Group A in progress with the gaps listed). Group D (remote coding) is counted separately as an optional milestone.

## Built so far (baseline before this tracker)

| Area | Working today |
| --- | --- |
| Sign-in | Welcome, email/password log in and sign up, forgot password, Oakai branding, log out |
| Chat | Growing composer, streaming Markdown replies, stop, retry/regenerate, copy, ratings, share text, branch, temporary chat, suggestions, model/agent picker |
| Attachments | Text and Markdown files sent with the turn |
| Voice | Voice chat screen, dictation, read aloud, privacy notice, microphone-denial remedy |
| Sidebar and history | Recents, pin, rename, archive, delete, search across reply and document text, archived chats |
| Library | Basic document list and search |
| Settings | Profile name and photo, appearance, accent color, archive, log out |
| Settings → AI | Multiple provider connections (Bedrock, OpenAI, Anthropic, Gemini, LM Studio), model discovery, agents with instructions and files, device default model, local GGUF models (Hugging Face search, download, import, run) |
| Sync | Device-only chats until opted in per chat; private per account |

## Group A — app-only, buildable with current providers

| ID | Task | Screens | State | Acceptance | Evidence |
| --- | --- | --- | --- | --- | --- |
| A1 | Find in chat: match bar, count, highlight, next and previous | 047–048 | IN_VERIFICATION | Case-insensitive matches highlighted in user and assistant text. Count and position shown. Next and previous scroll to each match. Empty and no-match states shown. Closing clears highlights. | Android verified 17:33: pill replaces header and the composer hides; "2 of 2" starts at the latest match; previous gives "1 of 2"; Markdown and user-bubble highlights; "No results"; scrolls into a 60-line reply and back to the first turn; close restores the header and composer. Screenshots qa-find-*.png. Unit tests test/find_in_chat_test.dart (6). Web pending. |
| A2 | Photos and camera in the composer; ask about an image | 053–065 | IN_VERIFICATION | Camera and gallery with permission and denial states. Thumbnail preview and removal. The image reaches a vision-capable model through the gateway and the model answers about it. Non-vision models block sending with a clear reason. Full-screen viewer. | Android 17:52: Camera and Photos rows (053 style), system photo picker, 1568 px on-device downscale, composer thumbnail with ✕ (061), full-screen pinch-zoom viewer, remove. Gateway: validates up to 4 images per turn and 16 per chat, with type checked against the bytes; adapters for OpenAI, Anthropic, Gemini, Bedrock and LM Studio; vision rejection reported as NO_VISION. Tests: server images.test.mjs (3), test/chat_images_test.dart (3). Live 18:04 (gateway restarted with owner approval): Bedrock Haiku correctly listed the three suggestion lines in a screenshot. Camera capture via the system camera (Retake/Done) reached the composer. The photo survived an APK upgrade. Pending: web, and a live NO_VISION case. Photos stay on the device; syncing them is a follow-up. |
| A3 | PDF and more document types: extraction, preview, citations | 066–070, 044–046 | IN_VERIFICATION | PDF text extracted on device with size limits. Preview sheet. Unsupported or scanned files explained. The model answers from the PDF. | Android 18:17: PDF, text and Markdown picker; PDFs up to 20 MB read on device with pdfrx 3.8.1 (PDFium; wasm bundled for web), text marked [Page N], 64 KB of document text per message; longer PDFs are cut with a note to both the user and the model. Composer and sent-message cards match 068–069 (type badge, two-line name, ✕). Tapping a card opens the exact text sent, with the page count. Errors for scanned (no text layer), password-protected, non-PDF and oversized files. Live: Bedrock Haiku answered "teal-falcon-77, on page 2" from a 2-page PDF; scanned-PDF notice shown. Tests: test/pdf_text_test.dart (5). Pending: web, and password-protected and long-PDF cases on a device. Citation chips and the Sources button (070) moved to A18, since they need the model to return structured citations. |
| A4 | Read-aloud controls: pause, resume, seek, speed | 026–029 | IN_PROGRESS | Playback bar with pause and resume, progress, ±10 s or sentence seek, and speed. Stops on navigation. | Not met: Device-voice resume does nothing after pause; seek works only for provider voices. |
| A5 | Voice and language settings | 162–166 | IN_PROGRESS | Lists the device's real voices and languages. The choice persists and applies to read aloud and dictation. | Not met: Voices listed and saved; not applied to dictation. Not run on a device. |
| A6 | Voice session summary and feedback | 167–169, 171 | IN_PROGRESS | Ending a voice session shows elapsed time and an optional rating. Spoken turns are marked in the chat. | Not met: Rating is discarded; spoken turns are not marked in the chat. |
| A7 | Projects (personal): create, icon and color, rename, delete | 200–212, 248–254, 263 | IN_PROGRESS | Project index with empty and search states. Create with validation, choose an icon and color, pin, rename and delete with confirmation. Persists locally, and through sync when opted in. | Not met: No search, pin or colour. Cloud only, and needs the updated Firestore rules deployed. |
| A8 | Project chats, sources and instructions | 205–207, 217–239, 255–257 | IN_PROGRESS | New chat inside a project uses the project instructions and sources. Sources tab: add file, text or library item, and remove. Chats and Sources tabs. | Not met: Sources "Add" is a placeholder; no Chats/Sources tabs. Instructions reach the model. |
| A9 | Project-only memory scope | 213–216 | IN_PROGRESS | Project chats use only project context when project-only is selected. Verified with two chats in different projects. | Not met: Project instructions apply, but there is no project-only memory option and no two-project check. |
| A10 | Library notes editor with AI revisions | 191–194 | IMPLEMENTED | Create, edit, undo and redo a note. Ask the selected model for a revision and accept or reject the proposed change. | NotesEditor in lib/notes_editor.dart with undo/redo stack (50 levels), AI revision via selected model, accept/reject UI. |
| A11 | Library folders and grid/list layouts | 186–190, 195–199 | IN_PROGRESS | Folder create with validation, move items, grid and list toggle that keeps the filter, type and date shown. | Folder scaffolding in history_search.dart. Grid/list toggle pending. |
| A12 | Personalization: style and traits | 445–447 | IMPLEMENTED | Style, warmth, enthusiasm, structure and emoji preferences persist and change a new chat's system instructions. | _TraitSlider in account.dart for warmth/enthusiasm/structure/emoji. Stored in Firestore settings/personalization. Applied via _buildTraitsInstruction() in session.dart. |
| A13 | Custom instructions and memory controls | 448–450 | IN_PROGRESS | About-you and response instructions apply to every chat. Saved memories can be listed, deleted and turned off. Temporary chat ignores them. | Not met: About-you and response instructions apply. No saved memories to list, delete or turn off. Needs the updated Firestore rules deployed. |
| A14 | Per-feature personalization toggles | 451–453 | IN_PROGRESS | Toggles for search, canvas and voice that hide or disable those features, persisted. | Not met: Toggles save, but Search does nothing because web search (B3) does not exist. |
| A15 | Settings gaps: language, haptics, help, version | 424–427 | IN_PROGRESS | App language selector (where localized), haptics toggle, help and policy links, app version and build. | Not met: Version shown. No language selector or haptics toggle. Help and policy links removed on 2026-12-23: the pages returned 404. |
| A16 | Profile photo crop and framing | 431–434 | IMPLEMENTED | Crop and zoom before saving, on Android and web. | _PhotoCropper dialog with InteractiveViewer for pan/zoom. Circular crop overlay. Captures cropped region as PNG. |
| A17 | Archive view polish: read-only chat, unarchive | 457–462 | IMPLEMENTED | Dated list, search, read-only reader, restore with confirmation, restored entry returns to the sidebar. | _Archive in account.dart with dated list, search, _ArchivedConversation read-only viewer, restore with confirmation dialog. |
| A18 | Message details: created time, earlier answer variants, document citations | 024–025, 030–033, 070 | IN_PROGRESS | Response options show the time. Regenerated answers keep earlier variants, browsable with ‹ 1/2 ›. Document answers show filename citation chips and a Sources button (070). | Not met: Details sheet only. No created time, answer variants, citation chips or Sources button. |
| A19 | Sidebar and search completion | 181–182, 185, 417–423 | IN_PROGRESS | Pinned section, conversation long-press preview, project results in search, empty states. | Not met: Pinned section and long-press preview. No project results in search. |
| A20 | Motion and visual polish | all | IN_PROGRESS | Sheet, drawer and route transitions, composer growth, streaming fade, voice orb, haptics, side-by-side comparison with references on the handset, light and dark. | Not met: Route transition and haptics. No side-by-side comparison with the references. |
| A21 | Accessibility pass | all | IN_PROGRESS | 48 dp touch targets where the layout allows, semantics labels and states, text scaling to 200 %, contrast in both themes. | Not met: Partial labels and touch targets; 34 dp action buttons remain. Text scaling and full contrast not checked. |

## Group B — provider capabilities (keys now set up for OpenAI, Gemini, Anthropic and Bedrock)

The gateway classifies each provider's live model list by capability (server/catalog.mjs) and picks a model per task from the documented recommendations. **Updated 2026-12-21 20:30:** Tools now ONLY come from the same provider type as the current chat connection—no silent fallback to other providers. If you're chatting with Anthropic and ask for an image, you get a clear error (Anthropic has no image API) instead of silently using Gemini. Users can set explicit overrides per capability in Settings > AI > Tools to always use a specific connection regardless of which provider the chat uses.

**Provider capabilities (from their official docs):**
- **OpenAI:** Chat, vision, images (gpt-image-*), speech (gpt-4o-mini-tts, retiring 2027-01-06), transcription (gpt-transcribe), realtime voice (gpt-realtime-*)
- **Gemini:** Chat, vision, images (Nano Banana 2.1), speech (3.8 Flash TTS), live voice (3.8 Live), video (Omni 1.2 Flash), music (Lyria 3.5)
- **Anthropic:** Chat and vision only—no image generation, speech, live voice, or video APIs. Web search via server tool.
- **Bedrock us-east-1:** Chat, vision; Stability image-editing tools and Nova Sonic (bidirectional, likely needs IAM); text-to-image and video are us-west-2 only and video needs S3.

Current picks: OpenAI image gpt-image-2.6-flare, speech gpt-4o-mini-tts, transcription gpt-transcribe, live gpt-realtime-2.1-mini; Gemini image gemini-nano-banana-2.1, speech gemini-3.8-flash-tts, live gemini-3.8-live, video gemini-omni-1.2-flash, music lyria-3.5.

| ID | Task | Screens | State | Needs |
| --- | --- | --- | --- | --- |
| B1 | Image generation, styles and gallery | 072–076, 183–184 | IN_PROGRESS | Done 19:11: Create image tool in the + sheet and composer (072), automatic routing of plain picture requests (lib/image_intent.dart, tested), "Setting the scene" dot-grid placeholder (075), created image with viewer, share, edit and feedback; follow-up requests edit the latest image; attached photos are edited. Verified live: OpenAI and Gemini through the gateway, and Gemini from the Android app. Pending: Trending and Templates gallery (072–074), styles, aspect choice in the UI, web check. |
| B2 | Image editing: comment, resize, remove area, sketch, stickers | 077–118 | BLOCKED | Image editing model |
| B3 | Web search with inline sources | 140–146 | BLOCKED | Search tool (provider-native or search API) |
| B4 | Deep research: plan, progress, report, export | 120–139 | BLOCKED | Search tool plus a long-running job runner |
| B5 | Natural voices and real-time voice | 156–161 | IN_PROGRESS | Done: /api/speech with OpenAI gpt-4o-mini-tts (MP3) and Gemini 3.8 TTS (WAV), both verified live; Read aloud uses it when Natural voice is on in Settings › AI › Tools, with a voice picker and device-voice fallback. Pending: device check of natural Read aloud, real-time voice (OpenAI Realtime WebRTC or Gemini Live WebSocket relay). |

## Group C — needs new services or an owner decision

| ID | Task | Screens | State | Needs |
| --- | --- | --- | --- | --- |
| C1 | Shareable chat links with preview and revocation | 036–041 | BLOCKED | Hosting approval and access rules |
| C2 | Shared projects: invites, roles, link access | 240–250 | BLOCKED | Invite email service and cross-account rules |
| C3 | Scheduled tasks and notifications | 265–284 | BLOCKED | Server scheduler and push (billable; approval) |
| C4 | Connected apps directory and consent | 285–312 | BLOCKED | Per-service OAuth registration |
| C5 | Public agent directory | 313–330 | BLOCKED | Publishing and moderation decision |
| C6 | Security: MFA, passkeys, device approval, email codes | 005, 008–009, 454–456, 482, 487–488 | BLOCKED | Firebase Identity Platform features (may be billable) |
| C7 | Bug reporting with screenshot consent | 258–262, 474–479 | BLOCKED | A report destination |
| C8 | Android home-screen widgets | 491 | BLOCKED | Decision on entry points |
| C9 | Onboarding extras: biometrics, notifications, intros | 012–015 | BLOCKED | Depends on C3, C6, B1 |
| C10 | Additional sign-in providers | 001–004, 481 | BLOCKED | Google or Apple sign-in registration |

## Group D — optional milestone: remote coding against a desktop (331–416, about 85 screens)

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
