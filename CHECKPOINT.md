# Oakai checkpoint

Updated 2026-12-21, Denver time. This is the implementation ledger for the six steps of the Oakai project plan. The current gate is a development build. Release approval is pending. Engineering owns implementation and verification. The owner supplies private configuration, hardware access and any new spending or deployment decisions.

| ID | State | Evidence and remaining work |
| --- | --- | --- |
| 01 Access | Verified for development | One Firebase project registered on Android and web. Email/password, private profiles and avatar storage tested across Chrome, Android emulator and Edge. Anonymous and second-user access denied. Protected server credentials excluded from Git. |
| 02 First working chat | In progress | ca46b1c compiled on Android debug and web release. Browser sign-in and the five connection forms were reached. Firestore checks verified self access and denied anonymous and second-user reads and writes for chats, agents and AI settings. Temporary users could not enumerate owner connections or refresh the managed LM Studio connection. Still need two-device chat, cancellation and failure recovery. |
| 03 Connections and agents | Partial | Bedrock, LM Studio, OpenAI and direct Anthropic returned text in separate live adapter checks. Gemini model lookup worked. Its first prompt timed out at 60 seconds and its authorized retry returned a provider error after 77 seconds with no text. Ten offline Node protocol tests passed. Agent editor supports up to three reference text files totaling 24 KiB and opt-in date/time. Broader tool enforcement, key rotation and failure cases remain. |
| 04 Local inference | In progress | SmolLM2-135M-Instruct-Q4_K_M.gguf downloaded from bartowski/SmolLM2-135M-Instruct-GGUF at revision 09816acd5d99df7be770d85ea30822623dab342c. Local file size 105454432 bytes and SHA-256 matched the published metadata. Integration and offline generation need verification. |
| 05 Chat workflows | Partial | Drawer and desktop sidebar, model picker, streaming, history search, pin, rename, archive, delete, copy, retry and local sync controls implemented. Branching, temporary chats, richer attachments, projects, sharing, personalization and advanced service flows remain. |
| 06 Release checks | Pending | No signed Android release, hosted service, physical-phone test or iOS build. Production credentials, provider permissions and hosting decisions remain separate gates. |

## Current work

Prioritize the two-device chat test and clean up the interrupted session's two test accounts. Complete the GGUF library in lib and verify actual inference. The only new inference tests authorized for this step are two short LM Studio prompts and on-device GGUF tests. No new paid service is required. See [HAND_OFF.md](HAND_OFF.md) for permission boundaries and recovery.
