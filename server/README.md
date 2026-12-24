# Oakai development server

Use Node 24+ on Windows with `npm ci` in this directory. `npm test` runs adapter tests without credentials. The local server binds only to 127.0.0.1 on port 7357 and serves the Flutter web release from `build/web` alongside authenticated requests.

## Initialize the development key

Before starting the server, open PowerShell 7 on Windows as the user who will run Oakai. From the `server` directory, run the following command.

```powershell
.\init-key.ps1
```

The script creates a random 32-byte key and saves only its Windows DPAPI-protected form at `%USERPROFILE%\.config\oakai\provider-key.dpapi`. It checks that the current Windows user can open the key. Running it again verifies the existing key and leaves it unchanged. If verification fails, check the Windows account and computer or restore the original key. Replacing the key makes previously saved tokens unreadable.

For an isolated test, pass `-ConfigDirectory` with a fresh temporary directory. This option affects only the script. The server always looks in the default directory.

## Configure and run

Keep the development environment file at `%USERPROFILE%\.config\oakai\.env`. Use a private folder accessible only by the Windows user. Use the owner's actual Firebase UID in `OAKAI_OWNER_UID`. Set `FIREBASE_PROJECT_ID` and `GOOGLE_APPLICATION_CREDENTIALS` to the project ID and private Admin SDK file path. Owner connections are visible only to that UID.

The server reads these optional private settings.

- LM_STUDIO_BASE_URL, LM_STUDIO_API_TOKEN, LM_STUDIO_MODEL_ID
- AWS_REGION, AWS_BEARER_TOKEN_BEDROCK, BEDROCK_MODEL_ID, BEDROCK_ALLOW_CROSS_REGION
- OAKAI_APPROVED_PROFILE for the preconfigured Bedrock connection. The older OAKAI_TEST_* values are no longer read; the caps are in local.mjs.
- OPENAI_API_KEY, OPENAI_PROJECT_ID, OPENAI_MODEL_ID
- ANTHROPIC_API_KEY, ANTHROPIC_MODEL_ID
- GEMINI_API_KEY, GEMINI_MODEL_ID

Run `npm start` after building the web app. Use `adb reverse tcp:7357 tcp:7357` for the Android emulator or a connected development device.

The development server encrypts cloud connection tokens supplied through the app. The key does not protect the contents of `.env` or the Admin SDK file. Keep these files private and outside the checkout. When moving to a new computer, plan to reconnect providers or migrate to managed keys. Do not expose the local port to the LAN. Review provider terms before accepting credentials from anyone outside your own deployment.

Spending on the owner's keys is recorded in the Firestore document system/spend, with a cap per provider (local.mjs). The hosted and local servers share it. It starts from spend.json in the private folder the first time the local server records a cost. Each call reserves an upper estimate and settles to the reported usage at the prices in spend.mjs. It is an estimate and does not set a billing limit with any provider. Other providers bill their own accounts for messages sent by users.

## Host on Firebase

functions.mjs is the Firebase entry; index.mjs is the local one. Both use app.mjs. The website goes to Firebase Hosting and calls the function at its own address, because Hosting stops requests after 60 seconds. Hosting needs the Blaze plan. **Not deployed yet; get the owner's approval first.**

1. Sign in: `npx firebase-tools@16 login`
2. From this directory, store the settings without writing them to disk: `node hosting-settings.mjs | npx firebase-tools@16 functions:secrets:set OAKAI_SETTINGS --data-file -`
3. Deploy the server: `npx firebase-tools@16 deploy --only functions`. Note the run.app address of `gateway`.
4. Build with that address: `flutter build web --release --dart-define=OAKAI_API_ORIGIN=https://...run.app` and the same option for `flutter build apk`. Use the run.app address, not cloudfunctions.net.
5. Publish the website: `npx firebase-tools@16 deploy --only hosting`

After the first deployment, start a live voice call and leave it open to confirm that `watchlive` ends it after five minutes. Hosted code cannot reach LM Studio on a home network; the Android app connects to it directly.
