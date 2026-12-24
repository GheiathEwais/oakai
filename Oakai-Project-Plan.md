# Oakai • Android and web project plan

**Goal**  
Start a conversation in a familiar ChatGPT interface, choose a model or saved agent, and continue on another device when sync is enabled. Users manage their own provider connections. The web app uses the OpenAI Platform reference for desktop layout. Its developer console, billing dashboard, evaluations and visual workflow editor are outside this product brief.

**Planning status**  
The owner will operate **one Firebase project for Oakai**. Register Android and web as separate apps in [that same project](https://firebase.google.com/docs/projects/learn-more). They share Authentication, Firestore and, when enabled, Storage. One user can sign in from either app. Each user brings their own provider credentials in Settings and has a separate account, conversations, agents, files and connections. Users do not create a Firebase project. A future iOS client can join the same project.

Setup awaits the Firebase project details, the chosen test model and any authorization for paid inference. Use email and password for the initial test if enabled. Local conversations sync only when the user opts in to a specific chat.

**Development environment**  
Local checks found Flutter 3.50.3, Dart 3.14.3, Android SDK and NDK, a 2 GB Android emulator profile, Node.js and the LM Studio CLI. The emulator can exercise chat UI but cannot establish real-phone model performance. Firebase and FlutterFire commands were unavailable on PATH. A cached Firebase CLI exists. Authentication, app builds and inference remain unverified. The connected GitHub integration reported read-only access to the empty public repository. Local development can proceed independently of publication.

The owner's development settings are in `%USERPROFILE%\.config\oakai\.env` outside Git. This private plaintext file is for local setup and authorized testing only. Never bundle it in Flutter, publish it, or use its development credentials as a fallback for other users. Read only the required fields, treat blank settings as unavailable and keep paid tests disabled until a budget is authorized. No app is wired to this file yet.

**Owner decision, 2026-12-24**  
Local-model chats sync to the user's account by default, with a setting to keep new ones on the device. This replaces the per-chat opt-in described in this plan. The model still runs locally, and model files and LAN credentials never sync. Current status is in [TASKS.md](TASKS.md) and [CHECKPOINT.md](CHECKPOINT.md).

**First acceptance test**  
Sign in with a real Firebase development account. In Settings, connect the selected provider, check access and choose a real model. Send a prompt on Android, see incremental text, then open the same conversation on the web and reply. Return to Android and see the reply exactly once. A second user must be unable to read either the conversation or the connection. Repeat with cancellation, a lost connection and revoked access. A screenshot, successful compilation or model list alone does not pass this test.

## How the app should feel

Keep new configuration in **Settings → AI**. In chat, use one compact picker for the active model or agent. The composer, history, search and message actions should remain familiar. If no connection is ready, the first-use action opens setup. A failed connection offers a specific remedy. Never silently switch providers or upload a local conversation to finish a request.

| Area | Local Mobbin reference numbers | Oakai behavior |
| --- | --- | --- |
| Sign-in and first session | iOS 001–017 | Use Oakai branding, the configured sign-in methods, a clear path into the first conversation and recoverable errors. |
| Conversation | iOS 018–052 and 172–177 | Preserve the bottom composer, compact top controls, formatted responses, stop, retry, copy, branch, search, archive, delete and temporary chats. |
| Attachments and richer responses | iOS 053–171 | Preserve the action sheet, previews, progress and results. Check image, voice, research, web and tool support per connected model and service. |
| Navigation, library and projects | iOS 181–260 and 417–423 | Adapt the drawer to a persistent sidebar at wide widths. Include recent and pinned chats, search, files, project sources and scoped instructions. |
| Settings, profile and appearance | iOS 424–427, 445–466 | Follow grouped rows, nested settings, compact selectors, light and dark themes, personalization and archive controls. Insert the AI group here. |
| Desktop | Web 022–044, 309–324 and 325–342 | Use restrained navigation, broad content panes, keyboard interaction and focused dialogs. Keep the conversation central. |

The references are the ChatGPT iOS November 2026 and OpenAI Platform Web April 2026 exports. Use their proportions, spacing, hierarchy, transitions implied by adjacent frames and interaction states. Exclude the Mobbin attribution strip and device status bars from app content. Keep the exports outside the public repository. Use platform-native back, permission and keyboard behavior. Compare actual Android and browser screenshots with the matching references at each milestone.

### Settings → AI

- **Providers** supports multiple named connections, including multiple accounts at the same provider. Show authentication method, region or endpoint when relevant, connection health, last test, edit, rotate and remove. Warn about affected agents before removal.
- **Models** discovers accessible models per connection. Let users search, filter by capability, enable several models, select a default and enter an exact ID when discovery is restricted. A catalog listing is distinct from successful generation. Keep the provider visible when names overlap.
- **Agents** saves a name, instructions, one connection and model, optional files and an explicit list of permitted tools. Snapshot the chosen configuration for each turn. Enforce permissions outside the prompt. If the model or a file is unavailable, offer repair before starting.
- **Local models** supports Hugging Face search, filtering, variant selection, download management, GGUF import, local storage usage, load, unload and removal. Show the exact model, size, quantization, license, estimated memory needs and compatibility before download.

## Recommended implementation

| Component | Choice and reason |
| --- | --- |
| App | [Flutter](https://docs.flutter.dev/reference/supported-platforms) with one Dart codebase. Build adaptive mobile and desktop screens. Isolate platform-specific model execution, file access and network permissions. Keep iOS compatible and verify it later with [macOS and Xcode](https://docs.flutter.dev/platform-integration/ios/setup). |
| Identity and sync | [Firebase Authentication](https://firebase.google.com/docs/auth/flutter/password-auth) and Cloud Firestore. Use explicit owner checks and an account-scoped listener for conversations, settings and agents. Save completed turns or bounded checkpoints instead of writing every token to Firestore. |
| Cloud requests | A TypeScript service verifies each [Firebase ID token](https://firebase.google.com/docs/auth/admin/verify-id-tokens), authorizes the requested connection, streams the provider response and handles cancellation. Run the real service locally during development. [Cloud Run](https://firebase.google.com/docs/hosting/cloud-run) and Firebase Hosting are deployment candidates subject to approval. |
| Files | [Cloud Storage for Firebase](https://firebase.google.com/docs/storage/faqs-storage-changes-announced-sept-2024) with private per-user paths for synced files. Its Blaze requirement is a separate billing decision. Enforce ownership, file types and size limits. Keep local-only files in app storage. |
| Credential protection | Store cloud secrets only where the provider permits the chosen operating model. Use [Cloud KMS envelope encryption](https://cloud.google.com/kms/docs/envelope-encryption) for a hosted service. Keep ciphertext and wrapped keys in a server-only collection. Use a real OS-protected key for local development if KMS has not been authorized. Never put a decryption key in Firestore, a client bundle or Git. |

### Trust and data boundaries

1. Only the authenticated owner can see a connection's display metadata. A secret is write-only from the app. On the server, use a fixed destination per cloud provider and decrypt a credential only to handle an authorized request. Exclude credentials, message content and document text from diagnostics.
2. Scope threads, messages, agents, files and settings by authenticated user ID within the shared project. Deny access by default in [Firestore rules](https://firebase.google.com/docs/firestore/security/rules-conditions). [Server SDKs bypass those rules](https://firebase.google.com/docs/firestore/security/get-started), so the service must separately check ownership on every operation. Test direct client and server access using two distinct users in that project. A user must never be able to make requests with another user's connection.
3. LM Studio calls go directly to the configured host on the user's network. Downloaded GGUF inference runs on the device. Keep LAN credentials, model files and unsynced chat records out of Firebase. Local-model chats sync by default (owner decision, 2026-12-24). With the device-only setting on, new local chats stay in separate local storage, and uploading one requires an explicit preview of what will upload, including attachments.
4. Show a privacy warning before sending local material to a cloud model or network tool. A synced agent may reference a device-specific model. On a second device, ask the user to bind a compatible local model. Never substitute a cloud model automatically.
5. Use stable message IDs to prevent duplicate turns on reconnection. Preserve stopped or failed generations with an explicit state. Prevent retries from creating duplicate paid requests. On sign-out, isolate caches and stop active listeners. On deletion, remove owned files and secret references along with the record.

## Provider checklist

Each cloud integration requires a real, authorized development credential, an exact model, an agreed spend cap and a successful end-to-end test. Test discovery, generation, stop, invalid access, offline behavior and model-specific capabilities separately. Never invoke all discovered models to probe availability.

| Provider | Configuration and checks |
| --- | --- |
| [AWS Bedrock](https://docs.aws.amazon.com/bedrock/latest/APIReference/API_runtime_ConverseStream.html) | Source region, authentication method, allowed model or inference profile and cross-region policy. Check streaming permission and model access. Avoid automatic [Marketplace enrollment](https://docs.aws.amazon.com/bedrock/latest/userguide/model-access.html). |
| [OpenAI](https://developers.openai.com/api/docs/guides/streaming-responses) | Project-scoped credentials, accessible model and Responses streaming. For a hosted service, resolve the [services agreement, section 3.3(g)](https://openai.com/policies/services-agreement/) restriction on transferring API keys before accepting third-party keys. Server encryption by itself does not settle provider permission. |
| [Anthropic](https://platform.claude.com/docs/en/build-with-claude/streaming) | Claude API account, workspace if applicable, [model catalog](https://platform.claude.com/docs/en/api/models/list) and Messages streaming. Keep direct Anthropic access separate from Claude via Bedrock. |
| [Gemini](https://ai.google.dev/api/models) | Confirm Gemini Developer API or Vertex AI. Use the corresponding project, credentials, location where applicable, model capabilities and [generation API](https://ai.google.dev/api/generate-content). |
| [LM Studio](https://lmstudio.ai/docs/developer/core/server/serve-on-network) | User-provided local endpoint, [authentication](https://lmstudio.ai/docs/developer/core/authentication) and a loaded model. Prefer trusted HTTPS. Test the phone on the same network, Android permission denial, [browser local network access](https://developer.chrome.com/docs/modern-web-guidance/guides/security/local-network-access), CORS, server shutdown and reconnection. No public port forwarding. |
| [Hugging Face Hub](https://huggingface.co/docs/hub/api) and GGUF | Filter by task, author, format, size and quantization. Check [gated access](https://huggingface.co/docs/hub/models-gated), revision, license, file metadata, available storage and integrity. Support cancel and resume. Evaluate [llama.cpp on Android](https://github.com/ggml-org/llama.cpp/blob/master/docs/android.md) and [wllama in a web worker](https://github.com/ngxson/wllama). Validate imported and downloaded files offline on real hardware. Browser storage, memory and acceleration vary by device. |

## Delivery and evidence

| Step | Scope | Evidence needed before completion |
| --- | --- | --- |
| 01 • Access | Verify the selected Firebase development project, app IDs, sign-in, database location, server identity, model and approved budget. | A development account can authenticate, read and write only its permitted records, and reach the chosen provider. Document charges or limits before paid inference. |
| 02 • First working chat | Implement the first acceptance test above with a real provider and streaming on Android and web. | Redacted test results, phone and desktop screenshots, actual model ID, sync and cancellation results, and proof of cross-account denial. |
| 03 • Connections and agents | Add the remaining cloud connections, simultaneous accounts, model picker and saved agents. Add file and tool access only with the corresponding real services. | Verify each provider individually, including a revoked key and a missing model. Verify a denied tool cannot run and another user's file cannot be used. |
| 04 • Local inference | Connect to LM Studio on the LAN, then test a small approved GGUF on physical Android hardware and in a compatible browser. | Show offline generation with a downloaded model, a separate imported model, interrupted download recovery and a trace confirming local chat content stays local until opt-in. |
| 05 • ChatGPT workflows | Complete history, search, message actions, attachments, projects, library, sharing, personalization, privacy and appearance. Review the remaining reference journeys with the owner. | Track each journey against its reference screens, including empty, loading, error, recovery and dark-mode states. Record any missing behavior and the service it needs. |
| 06 • Release checks | Verify Android and web builds, accessibility, keyboard navigation, responsive layouts, data deletion, upgrades and rollback. | Test an installed build and served web build against the chosen environment. Record exact versions, commands, results, known gaps and a rollback procedure. Obtain approval before public upload or deployment. |

**Additional reference journeys**  
The exports also show advanced image editing and creation, voice, research and web search, memory, scheduled tasks, connected apps, shared projects, remote coding, identity checks, subscriptions and widgets. Keep them visible in the coverage review. Document which features need separate providers, permissions or a product decision. A corresponding screenshot does not establish API availability. Do not show controls that simulate success.

**Working agreement**  
Use only genuine integrations. If access is missing, stop the affected work and ask for it. Request secrets through an environment variable, an authenticated SDK profile or a user-controlled private file outside the checkout. Never ask for secret values in chat. Do not create billable resources, enable billing, publish to GitHub or deploy without specific authorization. At implementation start, use one status record, track evidence for each requirement and maintain checkpoint and handoff notes as described in the owner's engineering framework.
