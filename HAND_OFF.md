# Oakai handoff

Updated 2026-12-24 at 12:00 MST. Application code is on main, pushed to [GheiathEwais/oakai](https://github.com/GheiathEwais/oakai). [TASKS.md](TASKS.md) is the feature tracker (built, known problems, and Groups A–D). [CHECKPOINT.md](CHECKPOINT.md) is the evidence for the six plan steps. Update both when a task changes state.

## Where things stand

- **Working on the Android emulator:** chat, photos, PDFs, projects, Library and notes, custom instructions, AI setup, LM Studio listing, background downloads.
- **Working in Chrome:** sign-in, synced chats, a chat reply and OpenAI live voice with real speech.
- **Built but not proven:** speech in hands-free voice, natural Read aloud, the image sheet, photo crop, archive reader. Voice needs a physical phone.
- **Not started:** web search, deep research, saved memories, answer versions and citations, project sources, advanced image editing, all of Group C, and Group D.
- **In progress: moving off the owner's computer.** The gateway runs through its Firebase entry point locally; it is not deployed. See "Host on Firebase" in [server/README.md](server/README.md).
- **No other work is in progress.** The three merged agent worktrees and branches were removed 12-24.

## Do next

0. Deploy to Firebase after the owner signs in to the Firebase CLI, then build the APK against the hosted address.
1. Install build/app/outputs/flutter-apk/app-debug.apk on the owner's phone and check hands-free voice, live voice, dictation and read aloud there. Go through the owner's 12-23 feedback at the same time.
2. Check the web build at http://localhost:7357, starting with A1–A3 and A10, which only need the web to be complete.
3. Fix the known problems in TASKS.md.
4. Build web search (B3). It also makes the Search switch useful and opens the way to deep research.
5. Finish the Group A gaps: project sources and project-only memory, saved memories, answer versions and citations, voice language and rating.

## Waiting for the owner

- Firebase CLI sign-in for deployment.
- Resources for Group C, listed per row in TASKS.md.
- Whether video contribution consent (170) is out of scope.
- An uncommitted change to .mcp.json removes the Anthropic docs server. It was not made in this work and was left alone.

## Start up

1. Private settings, including .env, are in the .config/oakai folder under the user profile. Never commit or print them.
2. Run `npm --prefix server start` in the repository root if http://localhost:7357 does not answer. Restart it after changing anything in server/.
3. Reconnect Android with `adb reverse tcp:7357 tcp:7357`. Rebuild the web release after source edits. Commands are in [README.md](README.md).
4. The disposable test user and qa-mobbin.py in the private folder drive the emulator.

## Current implementation

- One Firebase project, oakai-app, holds sign-in, profiles, chats, agents, projects and preferences. Only the configured owner UID sees connections from the private environment. Other users add their own. Cloud keys are encrypted by the gateway. The key is DPAPI-protected on Windows and moves to Secret Manager for hosting; both must stay the same key.
- Firestore rules in the repository match the live ones as of 12-24. Project documents store `updated` as whole milliseconds; the rules reject timestamps and unlisted fields.
- Tool overrides live in users/{uid}/settings/tools, which only the gateway writes. Older values in settings/ai are still read until one is changed.
- Local-model chats save to the account by default (owner decision, 12-24). The switch is in AI setup › Local models. Temporary chats are never saved. Notes and folders stay on the device.
- Android downloads use the system DownloadManager and are verified by size and SHA-256 when the app next opens. A retry starts again from zero. GGUF files never sync.
- Replies default to 4,096 tokens through the gateway; the app sends a per-model choice stored on the device. server/spend.mjs holds the price table and the ledger. Update its prices when providers change theirs.
- Live voice uses POST /v1/live/sessions with a gpt-live model. For owner keys the gateway follows the session, ends it after five minutes and settles the ledger to the reported time.
- The Android file picker streams 256 KiB chunks on a worker. Do not return to whole-file loading, which crashed on large models.

## Authorization and recovery

Approved: GitHub pushes of this work, the 12-24 rules deployment, and testing within US$5 each on OpenAI, Anthropic and Gemini and US$10 of AWS credit on Bedrock (owner, 12-24). The gateway enforces those caps in the Firestore document system/spend, which the hosted and local servers share. Counted so far: OpenAI US$0.23, Gemini US$0.07, Anthropic US$0.01, Bedrock US$0.08 (a high estimate for the calls made before they were tracked). LM Studio and Hugging Face are free to use. Ask before further rule deployments, new services or any public deployment.

To undo the rules change, deploy live-firestore-before-2026-12-24.rules from the private folder; projects and custom instructions will then stop saving. The last commit before the 12-24 repairs is b68eea6. There is no deployed release to roll back.
