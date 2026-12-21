# Oakai

A Flutter app for Android and the web with one shared Firebase backend. This first checkpoint includes email and password sign-in, account creation, password reset, profile editing, and private profile photos.

## Run a checkout

Use Flutter 3.50.3 or a compatible Flutter stable release, Dart 3.14.3 or later, and the Android SDK. Install the [Firebase CLI](https://firebase.google.com/docs/cli) and [FlutterFire CLI](https://firebase.google.com/docs/flutter/setup). Sign in to the Google account that has access to the project.

```sh
flutter pub get
firebase login
flutterfire configure --project=oakai-app --platforms=android,web --android-package-name=app.oakai.android --web-app-id=1:462855327103:web:6d78b3fb5b40e3512bde4a
flutter analyze
flutter run -d chrome --web-port=7357
```

Select the existing **Oakai Android** and **Oakai Web** registrations. The generated files are `lib/firebase_options.dart` and `android/app/google-services.json`. Both are ignored by Git. For Android, start an emulator or connect an authorized device and use `flutter devices` followed by `flutter run -d` with its device ID. The Android application ID is `app.oakai.android`.

The browser origin for local development is **http://localhost:7357**. Storage also permits the corresponding loopback address and the two Firebase project hosting origins. To use another origin, review its permissions and update the bucket CORS policy explicitly.

## Security

The client uses Firebase Auth and accesses only the signed-in user's profile and avatar. Firestore and Storage rules are versioned here. Check the target project before changing deployed rules. The service account, local environment file and provider keys belong outside this repository. Never bundle administrator credentials, provider credentials or test account passwords in Flutter.

## Verification

Android debug and web release builds were exercised with temporary Firebase accounts. Tests covered sign-in and sign-out, Chrome to Android to Edge profile sync, private avatar upload and retrieval, denied anonymous and cross-account access, and cleanup. No production deployment or release signing has been performed.
