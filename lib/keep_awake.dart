import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _screen = MethodChannel('app.oakai.android/screen');

/// Keeps the screen on during a voice conversation. A screen timeout hides the
/// app, which pauses the microphone. Only Android supports this for now.
Future<void> keepAwake(bool on) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await _screen.invokeMethod<void>('keepAwake', on);
  } on PlatformException catch (_) {
    // The conversation still works with a normal screen timeout.
  } on MissingPluginException catch (_) {}
}
