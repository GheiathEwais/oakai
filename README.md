# Oakai

Oakai is a Flutter development app for Android and the web. Sign in with one Firebase account to manage chats, model preferences, profile photos and agents. Connect Amazon Bedrock, OpenAI, Anthropic, Gemini or a local LM Studio server. Import GGUF files or browse Hugging Face for single-file models.

See [the checkpoint](CHECKPOINT.md) for verification by feature and [the handoff](HAND_OFF.md) for current decisions, outstanding work and rollback. This project is in development. The gateway runs locally on Windows. No public deployment is configured.

## Run in VS Code on Windows

Open the checkout containing this file. The tested toolchain uses Flutter 3.50.3, Dart 3.14.3, Node.js 24 or later, PowerShell 7 and the Android SDK. For a new machine, install the [Firebase CLI](https://firebase.google.com/docs/cli) and [FlutterFire CLI](https://firebase.google.com/docs/flutter/setup). Sign in with a Google account that has access to the existing development project.

```powershell
flutter pub get
firebase login
flutterfire configure --project=oakai-app --platforms=android,web --android-package-name=app.oakai.android --web-app-id=1:462855327103:web:6d78b3fb5b40e3512bde4a
npm ci --prefix server
.\server\init-key.ps1
dart run llamadart:web_setup
dart run llamadart:web_setup --check
```

Select the existing Oakai Android and Oakai Web registrations. The generated client configurations in `lib/firebase_options.dart` and `android/app/google-services.json` are ignored. On a configured machine reuse them. The WebAssembly files in `web/webgpu_bridge` are downloaded and checked by the pinned llama runtime. They are also ignored.

Follow [server setup](server/README.md) to configure the owner UID, Firebase Admin SDK and any owner development connections in the private Windows profile. Keep that folder and the encryption key outside source control. A new machine cannot decrypt existing user connections without a key migration.

### Build, test and start

```powershell
flutter analyze --no-pub
flutter test --no-pub
npm --prefix server test
flutter build web --release --no-web-resources-cdn --no-pub
flutter build apk --debug --no-pub
npm --prefix server start
```

Open [Oakai on localhost](http://localhost:7357). The same server must handle the app and its authenticated API. The supported development origins are localhost and 127.0.0.1 on port 7357. Browser storage is specific to the origin and browser profile.

With one Android emulator or USB-debugging device connected, run these commands in a second terminal.

```powershell
adb devices
adb reverse tcp:7357 tcp:7357
adb install -r -t build/app/outputs/flutter-apk/app-debug.apk
```

Launch Oakai from the app drawer. Reapply the reverse mapping after reconnecting the device. For multiple devices use the appropriate `adb -s` selector. The debug app uses the loopback gateway. A native release needs an approved HTTPS service and the `OAKAI_API_ORIGIN` build setting. The current development server stays on loopback.

## Chat and privacy

- Open **Settings → AI setup**. Add a named provider, refresh its models, enable the ones you want, and select a default for new chats.
- A saved agent combines one model with instructions, up to three UTF-8 text or Markdown reference files totaling 24 KiB, and optional local date and time. Saved agent definitions and reference files sync even when the selected model is local. The selected model receives them on each turn.
- Cloud chat history syncs to Firestore. Each user's saved cloud keys are encrypted on the server. Credentials from the development environment are restricted to the configured Firebase UID.
- Direct LM Studio connections stay on the device. Connect to a trusted LAN endpoint and allow the browser to reach it. With HTTP the LAN connection is unencrypted. To continue a synced chat on another device, configure the same name, endpoint and model on both devices. The owner's managed LM Studio connection runs through the local development gateway.
- In **Local models**, choose **Import GGUF** or select a public file on Hugging Face. Check the model card, license and memory requirements first. Downloads check the pinned revision, byte count and SHA-256. Imported files are checked for a GGUF header and stored within the app. Model compatibility and performance depend on the device. The first message loads the model. Use **Unload from memory** to free the runtime.
- Chats with LM Studio and GGUF models save to your account by default, like cloud chats. The model still runs locally. To keep new ones on the device, turn on **AI setup → Local models → Keep new local chats on this device only**. A device-only chat can be uploaded later with **Chat options → Sync this chat**. Notes and folders stay on the device. Clearing site data or removing the app can erase local conversations and models. Model files are never synced.
- To use a GGUF agent on another device, sign in with the same account and install the exact same model file there. Oakai matches the file contents across devices. A missing default requires explicit model selection.
- **Temporary chat** is available before the first message. It keeps the conversation out of Oakai history. Your selected provider still receives messages and may retain them. Opening another chat ends the temporary session.
- **Branch in new chat** copies the conversation through the selected reply. A branch is saved in the same place as the original chat. Search matches both titles and message text in the current history view.

## Development limits

Review the [status ledger](CHECKPOINT.md) before enabling additional providers or running paid tests. Keep service-account data, private configuration, test users, model binaries and design exports out of Git. Use the checked-in Firebase rules for review. The live rules matched the repository on 2026-12-24. Do not deploy rules or open the gateway to other networks as part of routine startup.
