# Oakai handoff

Updated 2026-12-24 at 11:05 MST. Application code is at c4822f5 on main, pushed to [GheiathEwais/oakai](https://github.com/GheiathEwais/oakai). [TASKS.md](TASKS.md) is the feature tracker (built, known problems, and Groups A–D). [CHECKPOINT.md](CHECKPOINT.md) is the evidence for the six plan steps. Update both when a task changes state.

## Where things stand

- **Working on the Android emulator:** chat, photos, PDFs, projects, Library and notes, custom instructions, AI setup, LM Studio listing, background downloads.
- **Built but not proven:** speech in hands-free voice, OpenAI live voice, natural Read aloud, the image sheet, photo crop, archive reader. Voice needs a physical phone.
- **Not started:** web search, deep research, saved memories, answer versions and citations, project sources, advanced image editing, all of Group C, and Group D.
- **Nothing is in progress.** The three agent branches are merged. Their worktrees under .claude/worktrees hold no unique source and can be removed when the owner agrees (about 7.4 GB).

## Do next

1. Install build/app/outputs/flutter-apk/app-debug.apk on the owner's phone and check hands-free voice, dictation and read aloud there. Go through the owner's 12-23 feedback at the same time.
2. Check the web build at http://localhost:7357, starting with A1–A3 and A10, which only need the web to be complete.
3. Fix the known problems in TASKS.md. Numbers 1 and 2 need an owner decision on cost.
4. Build web search (B3). It also makes the Search switch useful and opens the way to deep research.
5. Finish the Group A gaps: project sources and project-only memory, saved memories, answer versions and citations, voice language and rating.

## Waiting for the owner

- Reply length limit and spending allowance for cloud chats on the owner's keys.
- Approval for one short paid live voice session (US$0.05 a minute plus the backend model; owner-key sessions stop at five minutes).
- Whether age and identity checks (010–011, 435–444) and video contribution consent (170) are out of scope.
- Group C decisions: hosting, email, push notifications, sign-in providers.
- An uncommitted change to .mcp.json removes the Anthropic docs server. It was not made in this work and was left alone.

## Start up

1. Private settings, including .env, are in the .config/oakai folder under the user profile. Never commit or print them.
2. Run `npm --prefix server start` in the repository root if http://localhost:7357 does not answer. Restart it after changing anything in server/.
3. Reconnect Android with `adb reverse tcp:7357 tcp:7357`. Rebuild the web release after source edits. Commands are in [README.md](README.md).
4. The disposable test user and qa-mobbin.py in the private folder drive the emulator.

## Current implementation

- One Firebase project, oakai-app, holds sign-in, profiles, chats, agents, projects and preferences. Only the configured owner UID sees connections from the private environment. Other users add their own. Cloud keys are encrypted on the local Windows gateway with a DPAPI-protected key; preserve that key.
- Firestore rules in the repository match the live ones as of 12-24. Project documents store `updated` as whole milliseconds; the rules reject timestamps and unlisted fields.
- Tool overrides live in users/{uid}/settings/tools, which only the gateway writes. Older values in settings/ai are still read until one is changed.
- Local-model chats save to the account by default (owner decision, 12-24). The switch is in AI setup › Local models. Temporary chats are never saved. Notes and folders stay on the device.
- Android downloads use the system DownloadManager and are verified by size and SHA-256 when the app next opens. A retry starts again from zero. GGUF files never sync.
- Live voice uses POST /v1/live/sessions with a gpt-live model. For owner keys the gateway follows the session, ends it after five minutes and settles the ledger to the reported time.
- The Android file picker streams 256 KiB chunks on a worker. Do not return to whole-file loading, which crashed on large models.

## Authorization and recovery

Approved: GitHub pushes of this work, the 12-24 rules deployment, and Bedrock Haiku for QA within US$1 (9 QA calls so far). OpenAI, Anthropic and Gemini share a separate US$1 cap; US$0.113 is used. Ask before other paid tests, LM Studio prompts, further rule deployments, new services or any public deployment.

To undo the rules change, deploy live-firestore-before-2026-12-24.rules from the private folder; projects and custom instructions will then stop saving. The last commit before the 12-24 repairs is b68eea6. There is no deployed release to roll back.
