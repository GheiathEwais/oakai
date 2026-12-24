import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, Uint8List;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'keep_awake.dart';
import 'session.dart';

const _blue = Color(0xff3884f5);
const _micUnavailable =
    'Check microphone permissions and speech recognition on this device.';
const _micDenied =
    'Microphone access is off for Oakai. Allow it in Settings › Apps › Oakai › Permissions to use voice.';
const _audioUnavailable =
    'Couldn’t read aloud. Check your device’s speech settings.';

/// Constructing FlutterTts takes over the plug-in's only callback channel, so
/// every caller must share one instance or completion events are lost.
final _deviceTts = FlutterTts();

/// Converts a user-facing speed (1.0 is normal) to the plug-in's scale. The
/// browser uses 1.0 as normal; every native platform uses 0.5.
double deviceSpeechRate(double speed, {bool web = kIsWeb}) =>
    web ? speed : speed / 2;

Future<bool> _openMic(SpeechToText speech) => speech.initialize(
  options: [
    SpeechToText.androidNoBluetooth,
    if (kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      SpeechToText.webDoNotAggregate,
  ],
);

/// A denied runtime permission makes initialize() fail without an error event,
/// so name the remedy here rather than a generic failure.
Future<String> _micProblem(SpeechToText speech) async => kIsWeb
    ? 'This browser doesn’t support dictation. Try a supported browser or type your message.'
    : await speech.hasPermission
    ? _micUnavailable
    : _micDenied;

bool _heardNothing(String code) =>
    const {'error_no_match', 'error_speech_timeout', 'no-speech'}.contains(code);

String _micError(String code) => switch (code) {
  'error_permission' || 'not-allowed' || 'service-not-allowed' =>
    kIsWeb
        ? 'Allow microphone access for this site in your browser settings to use voice.'
        : _micDenied,
  'error_network' || 'error_network_timeout' || 'network' =>
    'Speech recognition couldn’t connect. Check the network and try again.',
  _ when _heardNothing(code) =>
    'I didn’t hear any words. Tap the microphone to try again.',
  _ => _micUnavailable,
};

/// One controller per signed-in chat surface. Stop invalidates pending
/// recognition immediately, including results racing a navigation or sign-out.
class VoiceController extends ChangeNotifier implements VoiceMouth {
  VoiceController({required ValueChanged<String> onError}) {
    _onError = onError;
    _lifecycle = AppLifecycleListener(onHide: stop);
  }

  late final AppLifecycleListener _lifecycle;
  final _speech = SpeechToText();
  final _tts = _deviceTts;
  AudioPlayer? _player;
  StreamSubscription<void>? _done;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  Completer<void>? _clip;

  /// Completes when the clip started by [say] ends or is stopped.
  Completer<void>? _said;

  /// The device-voice chunk being read, kept so pause can resume it.
  String _chunk = '';

  /// Provider speech for one chunk of text, or null to use the device voice.
  Future<({Uint8List audio, String mime})> Function(String text)? natural;

  /// Device voice settings from Session; null or empty is the system default.
  String? deviceVoiceName;
  String? deviceVoiceLocale;

  ValueChanged<String>? _onError;
  TextEditingController? _target;
  String _prefix = '', _expected = '';
  bool _speaking = false;
  bool _paused = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _speed = 1.0;
  bool _usingNatural = false;
  int _epoch = 0;
  Timer? _timeout;
  bool get listening => _target != null;
  bool get speaking => _speaking;
  bool get paused => _paused;
  Duration get position => _position;
  Duration get duration => _duration;
  double get speed => _speed;
  bool get usingNatural => _usingNatural;
  double get progress => _duration.inMilliseconds > 0
      ? (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
      : 0.0;

  bool _current(int epoch) => _epoch == epoch && _onError != null;

  void _error(int epoch, String message) {
    if (!_current(epoch)) return;
    final said = _said;
    if (said != null && !said.isCompleted) {
      _said = null;
      unawaited(stop());
      said.completeError(OakError(message));
      return;
    }
    unawaited(stop());
    _onError?.call(message);
  }

  @override
  Future<void> stop() async {
    _epoch++;
    _timeout?.cancel();
    final mic = listening, audio = speaking;
    if (!mic && !audio) return;
    final said = _said;
    _said = null;
    _chunk = '';
    _target = null;
    _prefix = _expected = '';
    _speaking = false;
    _paused = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _usingNatural = false;
    unawaited(_positionSub?.cancel());
    unawaited(_durationSub?.cancel());
    _positionSub = _durationSub = null;
    // The speech plug-in is a singleton across sign-outs.
    if (mic) {
      _speech.errorListener = null;
      _speech.statusListener = null;
    }
    final player = _player;
    if (audio && player != null) {
      unawaited(_done?.cancel());
      _done = null;
      if (_clip?.isCompleted == false) _clip!.complete();
      unawaited(player.stop().catchError((_) {}));
    }
    if (audio) {
      _tts.startHandler = null;
      _tts.cancelHandler = null;
      _tts.errorHandler = null;
      _tts.completionHandler = null;
      _tts.continueHandler = null;
    }
    if (_onError != null) notifyListeners();
    try {
      if (mic && _speech.isAvailable) await _speech.cancel();
      if (audio) await _tts.stop();
    } catch (_) {
      _onError?.call(
        "Couldn’t stop voice. Check your device’s audio controls.",
      );
    } finally {
      if (said?.isCompleted == false) said!.complete();
    }
  }

  Future<void> pause() async {
    if (!speaking || _paused) return;
    _paused = true;
    notifyListeners();
    if (_usingNatural) {
      await _player?.pause();
    } else {
      _timeout?.cancel();
      await _tts.pause();
    }
  }

  Future<void> resume() async {
    if (!speaking || !_paused) return;
    _paused = false;
    notifyListeners();
    if (_usingNatural) {
      await _player?.resume();
    } else if (_chunk.isNotEmpty) {
      // The plug-in has no resume; speaking the same text again continues
      // from the word where it paused.
      await _utter(_epoch, _chunk);
    }
  }

  Future<void> seek(Duration target) async {
    if (!speaking || !_usingNatural) return;
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(0, _duration.inMilliseconds),
    );
    await _player?.seek(clamped);
    _position = clamped;
    notifyListeners();
  }

  void skipForward([Duration amount = const Duration(seconds: 10)]) {
    seek(_position + amount);
  }

  void skipBackward([Duration amount = const Duration(seconds: 10)]) {
    seek(_position - amount);
  }

  Future<void> setSpeed(double rate) async {
    _speed = rate.clamp(0.5, 2.0);
    notifyListeners();
    if (_usingNatural) {
      await _player?.setPlaybackRate(_speed);
    } else {
      await _tts.setSpeechRate(deviceSpeechRate(_speed));
    }
  }

  Future<void> dictate(TextEditingController input) async {
    if (listening) {
      // A tap on the mic finishes the phrase. Switching chats calls stop()
      // to discard any pending transcript.
      if (input != _target || !_speech.isListening) return stop();
      final epoch = _epoch;
      _timeout?.cancel();
      _timeout = Timer(const Duration(seconds: 3), stop);
      try {
        await _speech.stop();
      } catch (_) {
        _error(epoch, _micUnavailable);
      }
      return;
    }
    if (_onError == null) return;
    final epoch = _epoch + 1;
    await stop();
    if (!_current(epoch)) return;
    _target = input;
    _expected = input.text;
    _prefix = _expected.isEmpty || RegExp(r'\s$').hasMatch(_expected)
        ? _expected
        : '$_expected ';
    notifyListeners();
    try {
      final available = await _openMic(_speech);
      if (!_current(epoch)) return;
      if (!available) {
        final message = await _micProblem(_speech);
        _error(epoch, message);
        return;
      }
      _speech.errorListener = (error) =>
          _error(epoch, _micError(error.errorMsg));
      _speech.statusListener = (status) {
        if (!_current(epoch)) return;
        if (status == SpeechToText.doneStatus) {
          unawaited(stop());
        } else if (status == SpeechToText.notListeningStatus) {
          // Some platforms deliver the last words after closing the mic.
          _timeout?.cancel();
          _timeout = Timer(const Duration(seconds: 2), stop);
        }
      };
      _timeout = Timer(const Duration(seconds: 65), stop);
      await _speech.listen(
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          listenFor: const Duration(minutes: 1),
          pauseFor: const Duration(seconds: 5),
        ),
        onResult: (result) => _transcribe(epoch, result.recognizedWords),
      );
    } catch (_) {
      _error(epoch, _micUnavailable);
    }
  }

  void _transcribe(int epoch, String words) {
    final target = _target;
    if (!_current(epoch) || target == null || words.trim().isEmpty) return;
    if (target.text != _expected) {
      // A typed edit takes priority over a partial transcription.
      unawaited(stop());
      return;
    }
    _expected = _prefix + words.trim();
    target.value = TextEditingValue(
      text: _expected,
      selection: TextSelection.collapsed(offset: _expected.length),
    );
  }

  Future<void> read(String text) async {
    if (speaking) return stop();
    final plain = speakable(text).join('\n');
    if (plain.isEmpty) {
      return _onError?.call('This reply has no text to read aloud.');
    }
    await _start(plain, null);
  }

  /// Speaks [text] as given and completes when it ends or is stopped. Throws
  /// when no voice can play it.
  @override
  Future<void> say(String text) async {
    final said = Completer<void>();
    unawaited(_start(text, said));
    await said.future;
  }

  Future<void> _start(String text, Completer<void>? said) async {
    if (_onError == null || text.trim().isEmpty) {
      said?.complete();
      return;
    }
    final epoch = _epoch + 1;
    await stop();
    if (!_current(epoch)) {
      said?.complete();
      return;
    }
    _said = said;
    _speaking = true;
    notifyListeners();
    final voice = natural;
    if (voice != null) {
      try {
        await _playNatural(epoch, voice, _chunks(text.trim()));
        return;
      } catch (_) {
        if (!_current(epoch)) return;
        // A conversation would otherwise fail and warn on every sentence.
        if (said != null) natural = null;
        _onError?.call(
          'Natural voice is unavailable, so the device voice is reading.',
        );
      }
    }
    _usingNatural = false;
    try {
      await _tts.setSpeechRate(deviceSpeechRate(_speed));
      await _applyDeviceVoice();
    } catch (_) {
      return _error(epoch, _audioUnavailable);
    }
    if (!_current(epoch)) return;
    _tts.setErrorHandler((_) => _error(epoch, _audioUnavailable));
    _tts.setCancelHandler(() {
      if (_current(epoch)) unawaited(stop());
    });
    _tts.setStartHandler(() {
      if (_current(epoch)) _timeout?.cancel();
    });
    _tts.setContinueHandler(() {
      if (_current(epoch)) _timeout?.cancel();
    });
    await _speak(epoch, text.trim());
  }

  bool _voiceApplied = false;

  Future<void> _applyDeviceVoice() async {
    final name = deviceVoiceName ?? '', locale = deviceVoiceLocale ?? '';
    if (name.isNotEmpty) {
      await _tts.setVoice({'name': name, 'locale': locale});
      _voiceApplied = true;
    } else if (locale.isNotEmpty) {
      await _tts.setLanguage(locale);
      _voiceApplied = true;
    } else if (_voiceApplied) {
      try {
        await _tts.clearVoice();
        _voiceApplied = false;
      } catch (_) {
        // Browsers cannot clear a voice; the last one stays until a reload.
      }
    }
  }

  /// Splits at sentence or word edges below the gateway's 4,000 characters.
  static List<String> _chunks(String text, [int size = 3500]) {
    final out = <String>[];
    var rest = text;
    while (rest.length > size) {
      var end = rest.lastIndexOf(RegExp(r'[.!?]\s'), size);
      if (end < size ~/ 2) end = rest.lastIndexOf(RegExp(r'\s'), size);
      if (end <= 0) end = size;
      out.add(rest.substring(0, end + 1).trim());
      rest = rest.substring(end + 1).trimLeft();
    }
    if (rest.isNotEmpty) out.add(rest);
    return out;
  }

  /// Plays provider audio chunk by chunk, fetching the next while one plays.
  Future<void> _playNatural(
    int epoch,
    Future<({Uint8List audio, String mime})> Function(String) voice,
    List<String> parts,
  ) async {
    final player = _player ??= AudioPlayer();
    _usingNatural = true;
    await player.setPlaybackRate(_speed);
    unawaited(_positionSub?.cancel());
    unawaited(_durationSub?.cancel());
    _positionSub = player.onPositionChanged.listen((pos) {
      if (!_current(epoch)) return;
      _position = pos;
      notifyListeners();
    });
    _durationSub = player.onDurationChanged.listen((dur) {
      if (!_current(epoch)) return;
      _duration = dur;
      notifyListeners();
    });
    var next = voice(parts.first);
    for (var i = 0; i < parts.length; i++) {
      final clip = await next;
      if (!_current(epoch)) return;
      if (i + 1 < parts.length) next = voice(parts[i + 1]);
      final finished = _clip = Completer<void>();
      await _done?.cancel();
      _done = player.onPlayerComplete.listen((_) {
        if (!finished.isCompleted) finished.complete();
      });
      await player.play(BytesSource(clip.audio, mimeType: clip.mime));
      await finished.future;
      if (!_current(epoch)) return;
    }
    unawaited(stop());
  }

  Future<void> _speak(int epoch, String text) async {
    if (!_current(epoch)) return;
    // Small chunks keep long answers below platform utterance limits.
    var end = math.min(text.length, 1800);
    if (end < text.length) {
      final space = text.lastIndexOf(RegExp(r'\s'), end);
      if (space > 0) end = space;
      if (text.codeUnitAt(end) & 0xfc00 == 0xdc00) end--;
    }
    _tts.setCompletionHandler(() {
      if (!_current(epoch)) return;
      _timeout?.cancel();
      final rest = text.substring(end).trimLeft();
      if (rest.isEmpty) {
        unawaited(stop());
      } else {
        unawaited(_speak(epoch, rest));
      }
    });
    _chunk = text.substring(0, end);
    await _utter(epoch, _chunk);
  }

  Future<void> _utter(int epoch, String chunk) async {
    _timeout?.cancel();
    _timeout = Timer(
      const Duration(seconds: 12),
      () => _error(epoch, _audioUnavailable),
    );
    try {
      final result = await _tts.speak(chunk, focus: true);
      if (result == 0) _error(epoch, _audioUnavailable);
    } catch (_) {
      _error(epoch, _audioUnavailable);
    }
  }

  @override
  void dispose() {
    _onError = null;
    _lifecycle.dispose();
    unawaited(stop());
    unawaited(_done?.cancel());
    unawaited(_positionSub?.cancel());
    unawaited(_durationSub?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }

  /// Returns available device voices grouped by locale.
  static Future<List<({String name, String locale, String displayName})>> getDeviceVoices() async {
    final tts = _deviceTts;
    try {
      final voices = await tts.getVoices as List?;
      if (voices == null) return [];
      final result = <({String name, String locale, String displayName})>[];
      for (final v in voices) {
        if (v is! Map) continue;
        final name = v['name'] as String?;
        final locale = v['locale'] as String?;
        if (name == null || locale == null) continue;
        final displayName = name.replaceAll(RegExp(r'^com\.[a-z]+\.(speech|tts)\.'), '').replaceAll('_', ' ');
        result.add((name: name, locale: locale, displayName: displayName));
      }
      result.sort((a, b) => a.locale.compareTo(b.locale));
      return result;
    } catch (_) {
      return [];
    }
  }

  /// Returns available TTS languages.
  static Future<List<String>> getDeviceLanguages() async {
    final tts = _deviceTts;
    try {
      final languages = await tts.getLanguages as List?;
      if (languages == null) return [];
      return languages.whereType<String>().toList()..sort();
    } catch (_) {
      return [];
    }
  }
}

/// Playback bar for read-aloud with pause, seek, and speed controls.
class ReadAloudBar extends StatelessWidget {
  const ReadAloudBar({super.key, required this.voice});
  final VoiceController voice;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes;
    final seconds = d.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        if (!voice.speaking) return const SizedBox.shrink();
        final canSeek = voice.usingNatural && voice.duration.inMilliseconds > 0;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canSeek)
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    activeTrackColor: _blue,
                    inactiveTrackColor: colors.outlineVariant,
                    thumbColor: _blue,
                  ),
                  child: Slider(
                    value: voice.progress,
                    onChanged: (v) {
                      final target = Duration(
                        milliseconds: (v * voice.duration.inMilliseconds).round(),
                      );
                      voice.seek(target);
                    },
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (canSeek) ...[
                    Text(
                      _formatDuration(voice.position),
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      ' / ${_formatDuration(voice.duration)}',
                      style: TextStyle(
                        color: colors.outline,
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 12),
                    IconButton(
                      tooltip: 'Back 10 seconds',
                      icon: const Icon(Icons.replay_10_rounded, size: 22),
                      onPressed: voice.skipBackward,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                  IconButton.filled(
                    tooltip: voice.paused ? 'Resume' : 'Pause',
                    style: IconButton.styleFrom(
                      backgroundColor: _blue,
                      foregroundColor: Colors.white,
                    ),
                    icon: Icon(
                      voice.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      size: 24,
                    ),
                    onPressed: voice.paused ? voice.resume : voice.pause,
                  ),
                  if (canSeek)
                    IconButton(
                      tooltip: 'Forward 10 seconds',
                      icon: const Icon(Icons.forward_10_rounded, size: 22),
                      onPressed: voice.skipForward,
                      visualDensity: VisualDensity.compact,
                    ),
                  const SizedBox(width: 8),
                  PopupMenuButton<double>(
                    tooltip: 'Playback speed',
                    initialValue: voice.speed,
                    onSelected: voice.setSpeed,
                    itemBuilder: (_) => [
                      for (final s in _speeds)
                        PopupMenuItem(
                          value: s,
                          child: Text(
                            '${s}x',
                            style: TextStyle(
                              fontWeight: s == voice.speed
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${voice.speed}x',
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Stop reading',
                    icon: Icon(Icons.close_rounded, color: colors.onSurfaceVariant),
                    onPressed: voice.stop,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VoiceOrb extends StatelessWidget {
  const _VoiceOrb({this.active = false});
  final bool active;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: active ? 1.18 : 1,
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320),
    curve: Curves.easeInOut,
    child: const ClipOval(
      child: CustomPaint(size: Size.square(96), painter: _Sky()),
    ),
  );
}

class _Sky extends CustomPainter {
  const _Sky();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPaint(
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff7d7ef2), Color(0xff788cf8), Color(0xffd9e1ff)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-12, 65)
        ..cubicTo(15, 56, 34, 73, 51, 53)
        ..cubicTo(72, 20, 80, 38, 110, 22)
        ..lineTo(108, 120)
        ..lineTo(-12, 120)
        ..close(),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Color(0xfff7faff), Color(0xffe4e8fe)],
          stops: [0, .68, 1],
        ).createShader(Offset.zero & size)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
  }

  @override
  bool shouldRepaint(_Sky oldDelegate) => false;
}

/// Hears one spoken turn at a time.
abstract interface class VoiceEar {
  /// Opens the microphone for one turn. [onEnd] runs once, when the speaker
  /// pauses or hearing fails; a [problem] means trying again won't help.
  Future<void> listen({
    required ValueChanged<String> onWords,
    required void Function({String? problem}) onEnd,
  });

  /// Ends the turn early and keeps its words.
  Future<void> finish();

  /// Closes the microphone and discards the turn without calling back.
  Future<void> cancel();
}

/// Speaks one clip at a time.
abstract interface class VoiceMouth {
  /// Completes when [text] was spoken or stopped; throws if it can't be.
  Future<void> say(String text);
  Future<void> stop();
}

/// Answers one message.
abstract interface class VoiceBrain {
  /// Calls [onReply] with the whole reply so far as it streams in. Resolves
  /// to the final reply, or an error to show.
  Future<({String reply, String? error})> send(
    String text,
    ValueChanged<String> onReply,
  );
  void stop();
}

final _sentenceEnd = RegExp(
  r'''(?:[.!?…]+["'”’)\]*_]*(?=\s)|[。！？]+[”’」』]*)''',
);
final _abbreviation = RegExp(
  r'(?:^|[\s(])(?:\d{1,3}|[A-Za-z]|e\.g|i\.e|etc|vs|Mr|Mrs|Ms|Dr|St|No)\.$',
);

/// Splits Markdown into plain sentences to speak, leaving out code, reasoning
/// tags and symbols. With [done] false an unfinished last sentence is held
/// back, so the result for a growing reply only ever gains entries.
List<String> speakable(String markdown, {bool done = true}) {
  var text = markdown.replaceAll(
    RegExp(r'<think(?:ing)?>[\s\S]*?</think(?:ing)?>'),
    '',
  );
  final open = text.indexOf(RegExp(r'<think(?:ing)?>'));
  if (open >= 0) text = text.substring(0, open);
  final out = <String>[];
  void add(String raw) {
    final plain = _plain(raw);
    if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(plain)) out.add(plain);
  }

  String? fence;
  final lines = text.split('\n');
  for (final (i, line) in lines.indexed) {
    final whole = done || i < lines.length - 1;
    final mark = RegExp(r'^\s*(?:[-*+]\s+|\d+[.)]\s+)?(`{3,}|~{3,})')
        .firstMatch(line)
        ?.group(1);
    if (fence != null) {
      if (whole && mark != null && mark.startsWith(fence)) fence = null;
      continue;
    }
    if (mark != null) {
      fence = mark;
      continue;
    }
    final table = line.trimLeft().startsWith('|');
    if (table) {
      if (whole) {
        add(line.split('|').where((c) => c.trim().isNotEmpty).join(', '));
      }
      continue;
    }
    var start = 0;
    for (final end in _sentenceEnd.allMatches(line)) {
      final piece = line.substring(start, end.end);
      if (_abbreviation.hasMatch(piece)) continue;
      add(piece);
      start = end.end;
    }
    if (whole) add(line.substring(start));
  }
  return out;
}

String _plain(String raw) => raw
    .replaceAllMapped(
      RegExp(r'!?\[([^\]]*)\]\([^)]*\)'),
      (m) => m.group(1)!,
    )
    .replaceAll(RegExp(r'https?://\S+'), 'link')
    .replaceAll(RegExp(r'<[^>\s][^>]*>'), '')
    .replaceFirst(RegExp(r'^\s*(?:>\s*)*(?:#{1,6}\s+|[-*+]\s+)?'), '')
    .replaceFirst(RegExp(r'^\[[ xX]\]\s+'), '')
    .replaceAll(RegExp(r'\*+|~~|`|(?<!\w)_+|_+(?!\w)'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

enum VoicePhase { idle, listening, thinking, speaking, muted, paused, ended }

/// A hands-free conversation: listen, send, speak the reply, listen again,
/// until [end]. The microphone is never open while a reply is being spoken.
class VoiceConversation extends ChangeNotifier {
  VoiceConversation({
    required this._ear,
    required this._mouth,
    required this._brain,
  });

  final VoiceEar _ear;
  final VoiceMouth _mouth;
  final VoiceBrain _brain;

  /// Empty listening rounds before the microphone rests until a tap.
  static const _patience = 3;
  static const _backoff = Duration(milliseconds: 600);

  /// Lets the last spoken word fade before the microphone opens.
  static const _settle = Duration(milliseconds: 350);
  static const _maxClip = 1500;

  VoicePhase _phase = VoicePhase.idle;
  bool _muted = false;
  bool _disposed = false;
  String _words = '';
  String _heard = '';
  String _caption = '';
  String? _problem;
  int _exchanges = 0;
  int _empty = 0;

  // Every wait and callback belongs to one turn; a newer turn silences it.
  int _turn = 0;
  Timer? _next;
  Future<void> _sent = Future.value();
  List<String> _ready = const [];
  int _spoken = 0;
  bool _complete = false;
  bool _talking = false;

  VoicePhase get phase => _phase;
  bool get muted => _muted;

  /// What the user said, and the part of the reply being spoken.
  String get heard => _heard;
  String get caption => _caption;

  /// Whether this turn already has words to send.
  bool get hearing => _phase == VoicePhase.listening && _words.isNotEmpty;

  /// Why the conversation paused, when something went wrong.
  String? get problem => _problem;

  /// Replies completed in this conversation.
  int get exchanges => _exchanges;

  void _show(VoicePhase phase) {
    if (_disposed) return;
    _phase = phase;
    notifyListeners();
  }

  bool _stale(int turn) => turn != _turn || _phase == VoicePhase.ended;

  int _newTurn() {
    _next?.cancel();
    _talking = false;
    return ++_turn;
  }

  Future<void> start() async {
    if (_phase == VoicePhase.idle) await _listen();
  }

  Future<void> _listen() async {
    final turn = _newTurn();
    if (_muted) return _show(VoicePhase.muted);
    _words = '';
    _show(VoicePhase.listening);
    try {
      await _ear.listen(
        onWords: (text) {
          if (_stale(turn) || text.trim().isEmpty) return;
          _words = text.trim();
          _heard = _words;
          _caption = '';
          notifyListeners();
        },
        onEnd: ({problem}) {
          if (_stale(turn)) return;
          if (problem != null) {
            unawaited(_halt(problem));
          } else if (_words.isEmpty) {
            _nothingHeard();
          } else {
            unawaited(_ask(_words));
          }
        },
      );
    } catch (_) {
      if (!_stale(turn)) await _halt(_micUnavailable);
    }
  }

  void _nothingHeard() {
    _newTurn();
    _empty++;
    if (_empty >= _patience) return _show(VoicePhase.paused);
    _next = Timer(_backoff * (1 << (_empty - 1)), _listen);
  }

  Future<void> _ask(String text) async {
    final turn = _newTurn();
    _empty = 0;
    _ready = const [];
    _spoken = 0;
    _complete = false;
    _show(VoicePhase.thinking);
    // An interrupted reply may still be closing; sending over it is refused.
    await _sent;
    if (_stale(turn)) return;
    final sent = Completer<void>();
    _sent = sent.future;
    ({String reply, String? error}) result;
    try {
      result = await _brain.send(text, (reply) {
        if (_stale(turn)) return;
        _ready = speakable(reply, done: false);
        unawaited(_talk(turn));
      });
    } catch (_) {
      result = (reply: '', error: 'Couldn’t get a reply. Tap to continue.');
    } finally {
      sent.complete();
    }
    if (_stale(turn)) return;
    if (result.error != null) return _halt(result.error!);
    _ready = speakable(result.reply);
    if (_ready.isEmpty) _ready = const ['The reply is in the chat.'];
    _complete = true;
    _exchanges++;
    await _talk(turn);
  }

  /// Speaks every sentence that is ready, then waits for more or listens.
  Future<void> _talk(int turn) async {
    if (_talking) return;
    _talking = true;
    while (_spoken < _ready.length) {
      final clip = StringBuffer(_ready[_spoken++]);
      while (_spoken < _ready.length &&
          clip.length + _ready[_spoken].length < _maxClip) {
        clip.write(' ${_ready[_spoken++]}');
      }
      for (final part in VoiceController._chunks('$clip', _maxClip)) {
        _caption = part;
        _show(VoicePhase.speaking);
        try {
          await _mouth.say(part);
        } catch (e) {
          if (!_stale(turn)) {
            await _halt(e is OakError ? e.message : _audioUnavailable);
          }
          return;
        }
        if (_stale(turn)) return;
      }
    }
    _talking = false;
    if (!_complete) return _show(VoicePhase.thinking);
    _show(_muted ? VoicePhase.muted : VoicePhase.listening);
    if (!_muted) _next = Timer(_settle, _listen);
  }

  /// The orb: interrupts a reply, sends what was said so far, or resumes.
  Future<void> tap() async {
    switch (_phase) {
      case VoicePhase.idle || VoicePhase.ended:
        return;
      case VoicePhase.listening:
        if (_words.isNotEmpty) await _ear.finish();
      case VoicePhase.muted:
        await toggleMute();
      case VoicePhase.thinking || VoicePhase.speaking || VoicePhase.paused:
        final turn = _newTurn();
        _muted = false;
        _empty = 0;
        _problem = null;
        _caption = '';
        _show(VoicePhase.listening);
        await _silence();
        if (!_stale(turn)) await _listen();
    }
  }

  Future<void> toggleMute() async {
    if (_phase == VoicePhase.ended) return;
    _muted = !_muted;
    if (_muted && _phase == VoicePhase.listening) {
      _newTurn();
      _show(VoicePhase.muted);
      await _ear.cancel();
    } else if (!_muted && _phase == VoicePhase.muted) {
      _empty = 0;
      await _listen();
    } else {
      // A reply in progress keeps going; muting applies when it ends.
      _show(_phase);
    }
  }

  Future<void> _silence() async {
    _brain.stop();
    await Future.wait([_ear.cancel(), _mouth.stop()]);
  }

  Future<void> _halt(String? problem) async {
    _newTurn();
    _problem = problem;
    _show(VoicePhase.paused);
    await _silence();
  }

  /// Stops everything until a tap, for when the app leaves the screen.
  Future<void> pause() async {
    if (const {
      VoicePhase.idle,
      VoicePhase.paused,
      VoicePhase.ended,
    }.contains(_phase)) {
      return;
    }
    await _halt(null);
  }

  Future<void> end() async {
    if (_phase == VoicePhase.ended) return;
    _newTurn();
    _show(VoicePhase.ended);
    await _silence();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(end());
    super.dispose();
  }
}

class _DeviceEar implements VoiceEar {
  final _speech = SpeechToText();
  int _round = 0;
  Timer? _timer;

  @override
  Future<void> listen({
    required ValueChanged<String> onWords,
    required void Function({String? problem}) onEnd,
  }) async {
    final round = ++_round;
    void end({String? problem}) {
      if (round != _round) return;
      unawaited(cancel());
      onEnd(problem: problem);
    }

    void endWithin(Duration wait) {
      _timer?.cancel();
      _timer = Timer(wait, end);
    }

    final available = await _openMic(_speech);
    if (round != _round) return;
    if (!available) {
      final problem = await _micProblem(_speech);
      return end(problem: problem);
    }
    _speech.errorListener = (error) {
      final code = error.errorMsg;
      const retry = {'error_busy', 'error_client', 'error_server_disconnected'};
      end(
        problem: _heardNothing(code) || retry.contains(code)
            ? null
            : _micError(code),
      );
    };
    var opened = false, spoke = false;
    _speech.statusListener = (status) {
      if (round != _round) return;
      if (status == SpeechToText.listeningStatus) {
        opened = true;
      } else if (status == SpeechToText.doneStatus && opened) {
        end();
      } else {
        // The last words can follow the closed mic, and the previous turn's
        // status can arrive before this one opens.
        endWithin(const Duration(milliseconds: 2500));
      }
    };
    endWithin(const Duration(seconds: 65));
    await _speech.listen(
      listenOptions: SpeechListenOptions(
        listenMode: ListenMode.dictation,
        listenFor: const Duration(minutes: 1),
        pauseFor: const Duration(seconds: 8),
      ),
      onResult: (result) {
        if (round != _round) return;
        onWords(result.recognizedWords);
        if (!spoke &&
            result.recognizedWords.trim().isNotEmpty &&
            _speech.isListening) {
          spoke = true;
          _speech.changePauseFor(const Duration(seconds: 2));
        }
      },
    );
  }

  @override
  Future<void> finish() async {
    if (_speech.isListening) await _speech.stop();
  }

  @override
  Future<void> cancel() async {
    _round++;
    _timer?.cancel();
    // Dictation shares this plug-in; leave its listeners alone.
    if (_speech.errorListener == null && _speech.statusListener == null) return;
    _speech.errorListener = null;
    _speech.statusListener = null;
    try {
      if (_speech.isAvailable) await _speech.cancel();
    } catch (_) {
      // Already closed.
    }
  }
}

/// Sends spoken turns through the chat, so any model works.
class SessionBrain implements VoiceBrain {
  SessionBrain(this.session);
  final Session session;
  bool _active = false, _stopped = false;

  @override
  Future<({String reply, String? error})> send(
    String text,
    ValueChanged<String> onReply,
  ) async {
    if (session.selected == null) {
      return (reply: '', error: 'Choose a model in chat first.');
    }
    if (session.sending) {
      return (reply: '', error: 'Wait for the current reply to finish.');
    }
    final before = session.turns.length;
    var seen = '';
    String reply() {
      final last = session.turns.lastOrNull;
      return session.turns.length > before && last?['role'] == 'assistant'
          ? last!['text'] as String
          : '';
    }

    void changed() {
      // send() clears an earlier stop when it begins, so repeat it.
      if (_stopped && session.sending) return session.stop();
      final now = reply();
      if (now == seen) return;
      seen = now;
      onReply(now);
    }

    _active = true;
    _stopped = false;
    session.addListener(changed);
    try {
      await session.send(text);
    } finally {
      _active = false;
      session.removeListener(changed);
    }
    final done = reply();
    return (
      reply: done,
      error:
          session.error ??
          (done.isEmpty && !_stopped
              ? 'Couldn’t get a reply. Tap to try again.'
              : null),
    );
  }

  @override
  void stop() {
    if (!_active || _stopped) return;
    _stopped = true;
    if (session.sending) session.stop();
  }
}

/// Hands-free voice chat with the selected model.
class VoicePage extends StatefulWidget {
  const VoicePage({super.key, required this.session, required this.voice});
  final Session session;
  final VoiceController voice;

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  late final _conversation = VoiceConversation(
    ear: _DeviceEar(),
    mouth: widget.voice,
    brain: SessionBrain(widget.session),
  );

  @override
  void initState() {
    super.initState();
    unawaited(keepAwake(true));
    unawaited(_begin());
  }

  Future<void> _begin() async {
    await widget.voice.stop();
    await widget.voice.setSpeed(widget.session.speechSpeed);
    if (mounted) await _conversation.start();
  }

  @override
  void dispose() {
    unawaited(keepAwake(false));
    _conversation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => VoiceConversationView(
    conversation: _conversation,
    title: widget.session.selected?.label ?? 'Voice',
  );
}

class VoiceConversationView extends StatefulWidget {
  const VoiceConversationView({
    super.key,
    required this.conversation,
    required this.title,
  });
  final VoiceConversation conversation;
  final String title;

  @override
  State<VoiceConversationView> createState() => _VoiceConversationViewState();
}

class _VoiceConversationViewState extends State<VoiceConversationView> {
  final _clock = Stopwatch()..start();
  late final AppLifecycleListener _lifecycle;
  bool _closing = false;
  VoiceConversation get talk => widget.conversation;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: talk.pause);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _clock.stop();
    unawaited(talk.end());
    final route = ModalRoute.of(context);
    if (talk.exchanges > 0) {
      await showDialog<void>(
        context: context,
        builder: (_) => VoiceSessionSummary(
          duration: _clock.elapsed,
          exchanges: talk.exchanges,
        ),
      );
    }
    if (mounted && (route?.isCurrent ?? false)) Navigator.pop(context);
  }

  (String, String?) get _status => switch (talk.phase) {
    VoicePhase.idle => ('Starting…', null),
    VoicePhase.listening => (
      'Listening…',
      talk.hearing
          ? 'Pause to send, or tap to send now'
          : 'Go ahead, I’m listening',
    ),
    VoicePhase.thinking => ('Thinking…', 'Tap to interrupt'),
    VoicePhase.speaking => ('Speaking…', 'Tap to interrupt'),
    VoicePhase.muted => ('Muted', 'Tap to unmute'),
    VoicePhase.paused => ('Paused', 'Tap to continue'),
    VoicePhase.ended => ('Ended', null),
  };

  String get _action => switch (talk.phase) {
    VoicePhase.listening => 'Send now',
    VoicePhase.thinking || VoicePhase.speaking => 'Interrupt',
    VoicePhase.muted => 'Unmute',
    _ => 'Continue',
  };

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) unawaited(_close());
    },
    child: Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListenableBuilder(
              listenable: talk,
              builder: (context, _) => _body(context),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _body(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (status, hint) = _status;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Column(
            children: [
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              _Elapsed(clock: _clock),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(height: 20),
                    Semantics(
                      button: true,
                      label: _action,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: talk.tap,
                        child: Opacity(
                          opacity:
                              talk.phase == VoicePhase.muted ||
                                  talk.phase == VoicePhase.paused
                              ? .5
                              : 1,
                          child: _VoiceOrb(
                            active:
                                talk.phase == VoicePhase.listening ||
                                talk.phase == VoicePhase.speaking,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                          fontSize: 17,
                        ),
                      ),
                    ),
                    if (hint != null)
                      Text(
                        hint,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 14,
                        ),
                      ),
                    if (talk.problem != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        talk.problem!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.error, fontSize: 15),
                      ),
                    ],
                    if (talk.heard.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Text(
                        talk.heard,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 16,
                          height: 1.4,
                        ),
                      ),
                    ],
                    if (talk.caption.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        talk.caption,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 18,
                          height: 1.42,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: talk.muted ? 'Unmute' : 'Mute',
                isSelected: talk.muted,
                onPressed: talk.toggleMute,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(60),
                  backgroundColor: talk.muted
                      ? colors.onSurface
                      : colors.surfaceContainerHigh,
                  foregroundColor: talk.muted
                      ? colors.surface
                      : colors.onSurface,
                ),
                icon: Icon(
                  talk.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                ),
              ),
              const SizedBox(width: 40),
              IconButton(
                tooltip: 'End voice',
                onPressed: _close,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(60),
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.clock});
  final Stopwatch clock;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Text(
      _clockText(widget.clock.elapsed),
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 13,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

String _clockText(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Shown once when a voice session with at least one reply ends.
class VoiceSessionSummary extends StatelessWidget {
  const VoiceSessionSummary({
    super.key,
    required this.duration,
    required this.exchanges,
  });
  final Duration duration;
  final int exchanges;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Voice session ended'),
    content: Text(
      '${_clockText(duration)} · $exchanges '
      '${exchanges == 1 ? 'reply' : 'replies'}',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}
