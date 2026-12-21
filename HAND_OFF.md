# Oakai handoff

Updated 2026-12-21, Denver time. Open the folder containing this file in VS Code. [CHECKPOINT.md](CHECKPOINT.md) is the status ledger. The owner's project plan defines acceptance steps 01–06. The planning assumptions about missing Firebase access, an empty repository and a pending server are obsolete.

## What changed

The public [main branch](https://github.com/GheiathEwais/oakai) was verified at ca46b1c on resumption. That commit includes chat, AI settings, agent editing and per-chat sync. Commit e730647 covers streaming errors and Windows key initialization. Commit 1eed12b contains the provider gateway and security rules. Commit cbd473b contains the signed-in profile flow.

Resumed in VS Code and connected the GGUF runtime and device storage to the chat picker and AI settings. The new local library supports public Hugging Face discovery, quantization filtering, downloads with integrity checks, local import, memory unloading and removal. Direct LM Studio connections use an account-scoped identifier derived from the server origin and connection name, so a second device can rejoin a synced chat after configuring its own token. Both approved LM Studio prompts have now been used. See the checkpoint for exact test outcomes.

## Development boundaries

- Use one Firebase project, oakai-app, with existing Android package app.oakai.android and the Oakai Web registration. Email/password, Firestore and Storage are enabled. Keep the owner account untouched during tests.
- The Node.js development gateway runs on Windows loopback. Only the configured owner UID receives the environment connections. Other users add their own. Cloud keys use authenticated encryption and a Windows user-bound DPAPI key. Preserve that key. Client Firebase config, the Admin SDK file, environment, credentials, downloaded models and Mobbin exports stay outside Git.
- LM Studio uses a trusted LAN. Keep local conversations on device unless the user explicitly chooses to sync an individual chat. A saved agent and its reference files sync separately. Never silently change providers.
- The owner authorized GitHub sync as GheiathEwais. Do not deploy publicly or enable new billable services. The development allowances are US$1 for the approved Bedrock profile and a separate US$1 combined for OpenAI, Anthropic and Gemini. The approved direct cloud prompts and single Gemini retry were attempted. Actual charges are unknown. Do not repeat them without approval.
- Target Android and web first. iOS needs a Mac for verification. Use ChatGPT for the conversation and settings reference, and the Platform export for desktop layout.

## Recovery

Use the setup instructions in [README.md](README.md) and [server/README.md](server/README.md). For a regression, check out the previously verified commit in a separate worktree, regenerate client configuration, rebuild, and run the private gateway from that checkout. Do not roll back deployed access rules to test mode or delete user data. No release has been deployed.
