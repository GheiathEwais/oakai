# Oakai development server

Use Node 24+ on Windows with `npm ci` in this directory. `npm test` runs adapter tests without credentials. The server binds only to 127.0.0.1 on port 7357 and serves the Flutter web release from `build/web` alongside authenticated requests. Run `npm start` after building the web app. Use `adb reverse tcp:7357 tcp:7357` for the Android emulator or a connected development device.

Keep the development environment file at `%USERPROFILE%\.config\oakai\.env`. Use a private folder accessible only by the Windows user. Use the owner's actual Firebase UID in `OAKAI_OWNER_UID`. Set `FIREBASE_PROJECT_ID` and `GOOGLE_APPLICATION_CREDENTIALS` to the project ID and private Admin SDK file path. Owner connections are visible only to that UID.

The server reads these optional private settings.

- LM_STUDIO_BASE_URL, LM_STUDIO_API_TOKEN, LM_STUDIO_MODEL_ID
- AWS_REGION, AWS_BEARER_TOKEN_BEDROCK, BEDROCK_MODEL_ID, BEDROCK_ALLOW_CROSS_REGION
- OAKAI_APPROVED_PROFILE, OAKAI_TEST_PROVIDER, OAKAI_TEST_CURRENCY, OAKAI_TEST_MAX_SPEND for the authorized Bedrock development test
- OPENAI_API_KEY, OPENAI_PROJECT_ID, OPENAI_MODEL_ID
- ANTHROPIC_API_KEY, ANTHROPIC_MODEL_ID
- GEMINI_API_KEY, GEMINI_MODEL_ID

User-supplied cloud connection tokens are encrypted on the development server. The local encryption key is protected by Windows DPAPI in `provider-key.dpapi`. Keep that key on this computer. Rebinding credentials or migrating to managed keys is required before switching the server to another computer. Do not publish this server or expose the port to the LAN. Review provider terms before accepting credentials from anyone outside your own deployment.

The development budget file records conservative reservations on this machine. It does not set an AWS account billing limit. Other providers bill their own accounts for messages sent by users.
