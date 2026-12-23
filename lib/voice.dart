import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, Uint8List;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'session.dart';

const _blue = Color(0xff3884f5);
const _micUnavailable =
    'Check microphone permissions and speech recognition on this device.';
const _micDenied =
    'Microphone access is off for Oakai. Allow it in Settings › Apps › Oakai › Permissions to use voice.';
const _audioUnavailable =
    'Couldn’t read aloud. Check your device’s speech settings.';

/// One controller per signed-in chat surface. Stop invalidates pending
/// recognition immediately, including results racing a navigation or sign-out.
class VoiceController extends ChangeNotifier {
  VoiceController({required ValueChanged<String> onError}) {
    _onError = onError;
    _lifecycle = AppLifecycleListener(onHide: stop);
  }

  late final AppLifecycleListener _lifecycle;
  final _speech = SpeechToText();
  late final _tts = FlutterTts();
  AudioPlayer? _player;
  StreamSubscription<void>? _done;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  Completer<void>? _clip;

  /// Provider speech for one chunk of text, or null to use the device voice.
  Future<({Uint8List audio, String mime})> Function(String text)? natural;

  /// Device voice settings from Session.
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
    unawaited(stop());
    _onError?.call(message);
  }

  Future<void> stop() async {
    _epoch++;
    _timeout?.cancel();
    final mic = listening, audio = speaking;
    if (!mic && !audio) return;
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
    }
    if (_onError != null) notifyListeners();
    try {
      if (mic && _speech.isAvailable) await _speech.cancel();
      if (audio) await _tts.stop();
    } catch (_) {
      _onError?.call(
        "Couldn’t stop voice. Check your device’s audio controls.",
      );
    }
  }

  Future<void> pause() async {
    if (!speaking || _paused) return;
    _paused = true;
    notifyListeners();
    if (_usingNatural) {
      await _player?.pause();
    } else {
      await _tts.pause();
    }
  }

  Future<void> resume() async {
    if (!speaking || !_paused) return;
    _paused = false;
    notifyListeners();
    if (_usingNatural) {
      await _player?.resume();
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
      await _tts.setSpeechRate(_speed);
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
      final available = await _speech.initialize(
        options: [
          SpeechToText.androidNoBluetooth,
          if (kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            SpeechToText.webDoNotAggregate,
        ],
      );
      if (!_current(epoch)) return;
      if (!available) {
        // A denied runtime permission makes initialize() fail without an
        // error event, so name the remedy here rather than a generic failure.
        final denied = !kIsWeb && !await _speech.hasPermission;
        if (!_current(epoch)) return;
        _error(
          epoch,
          kIsWeb
              ? 'This browser doesn’t support dictation. Try a supported browser or type your message.'
              : denied
              ? _micDenied
              : _micUnavailable,
        );
        return;
      }
      _speech.errorListener = (error) {
        final message = switch (error.errorMsg) {
          'error_permission' || 'not-allowed' || 'service-not-allowed' =>
            kIsWeb
                ? 'Allow microphone access for this site in your browser settings to use voice.'
                : _micDenied,
          'error_network' || 'error_network_timeout' || 'network' => 'Speech recognition couldn’t connect. Check the network and try again.',
          'error_no_match' || 'error_speech_timeout' || 'no-speech' =>
            'I didn’t hear any words. Tap the microphone to try again.',
          _ => _micUnavailable,
        };
        _error(epoch, message);
      };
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
    if (_onError == null || text.trim().isEmpty) return;
    final epoch = _epoch + 1;
    await stop();
    if (!_current(epoch)) return;
    _speaking = true;
    notifyListeners();
    final voice = natural;
    if (voice != null) {
      try {
        await _playNatural(epoch, voice, _chunks(text.trim()));
        return;
      } catch (_) {
        if (!_current(epoch)) return;
        _onError?.call(
          'Natural voice is unavailable, so the device voice is reading.',
        );
      }
    }
    _usingNatural = false;
    await _tts.setSpeechRate(_speed);
    if (deviceVoiceName != null) {
      await _tts.setVoice({'name': deviceVoiceName!, 'locale': deviceVoiceLocale ?? ''});
    } else if (deviceVoiceLocale != null) {
      await _tts.setLanguage(deviceVoiceLocale!);
    }
    _tts.setErrorHandler((_) => _error(epoch, _audioUnavailable));
    _tts.setCancelHandler(() {
      if (_current(epoch)) unawaited(stop());
    });
    _tts.setStartHandler(() {
      if (_current(epoch)) _timeout?.cancel();
    });
    await _speak(epoch, text.trim());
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
    _timeout = Timer(
      const Duration(seconds: 12),
      () => _error(epoch, _audioUnavailable),
    );
    try {
      final result = await _tts.speak(text.substring(0, end), focus: true);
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
    final tts = FlutterTts();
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
    final tts = FlutterTts();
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

class VoiceIntro extends StatelessWidget {
  const VoiceIntro({super.key, required this.onStart});
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _VoiceOrb(),
              const SizedBox(height: 20),
              const Text(
                'Meet Oakai Voice',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Speak your message, review it before sending and hear replies aloud.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 15,
                  height: 1.33,
                ),
              ),
              const SizedBox(height: 20),
              DecoratedBox(
                decoration: const ShapeDecoration(
                  shape: StadiumBorder(),
                  shadows: [
                    BoxShadow(
                      color: Color(0x0f000000),
                      blurRadius: 16,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: OutlinedButton(
                  onPressed: onStart,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(120, 44),
                    backgroundColor: colors.surface,
                    side: BorderSide(color: colors.outlineVariant, width: .6),
                    textStyle: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  child: const Text('Start Voice'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoiceOrb extends StatelessWidget {
  const _VoiceOrb({this.active = false});
  final bool active;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: active ? 1.18 : 1,
    duration: const Duration(milliseconds: 320),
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

/// A push-to-talk conversation. Only the Send action calls Session.send.
class VoicePage extends StatefulWidget {
  const VoicePage({super.key, required this.session, required this.voice});
  final Session session;
  final VoiceController voice;

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  final _draft = TextEditingController();
  final _startTime = DateTime.now();
  late final int _initialTurnCount;
  Session get session => widget.session;
  VoiceController get voice => widget.voice;
  int get _turnCount => session.turns.length;
  int get _voiceExchanges => ((session.turns.length - _initialTurnCount) / 2).ceil();

  @override
  void initState() {
    super.initState();
    _initialTurnCount = session.turns.length;
  }

  String get _reply {
    final last = session.turns.lastOrNull;
    return last?['role'] == 'assistant' ? last!['text'] : '';
  }

  Future<void> _submit() async {
    final message = _draft.text.trim();
    if (message.isEmpty ||
        session.sending ||
        voice.listening ||
        session.selected == null) {
      return;
    }
    FocusScope.of(context).unfocus();
    unawaited(voice.stop());
    final epoch = voice._epoch;
    final turns = session.turns.length;
    _draft.clear();
    await session.send(message);
    if (!mounted ||
        !voice._current(epoch) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (session.turns.length <= turns) {
      _draft.text = message;
      return;
    }
    if (session.error == null && _reply.isNotEmpty) await voice.read(_reply);
  }

  @override
  void dispose() {
    unawaited(voice.stop());
    _draft.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    unawaited(voice.stop());
    final duration = DateTime.now().difference(_startTime);
    final exchanges = _voiceExchanges;
    if (exchanges > 0 && mounted) {
      await showDialog<int?>(
        context: context,
        builder: (_) => VoiceSessionSummary(
          duration: duration,
          exchanges: exchanges,
        ),
      );
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _close();
    },
    child: Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListenableBuilder(
              listenable: Listenable.merge([session, voice, _draft]),
              builder: (_, _) => _conversation(context),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _conversation(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final listening = voice.listening;
    final speaking = voice.speaking;
    final busy = session.sending;
    final selected = session.selected;
    final status = listening
        ? 'Listening…'
        : busy
        ? 'Responding…'
        : speaking
        ? 'Reading aloud'
        : _draft.text.trim().isNotEmpty
        ? 'Review your message'
        : 'Tap the microphone to speak';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  selected?.label ?? 'Choose a model in chat',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'Close voice',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, size: 22),
              ),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_turnCount > 0)
                    _SessionStats(
                      turnCount: _turnCount,
                      startTime: _startTime,
                      colors: colors,
                    ),
                  _VoiceOrb(active: listening || speaking),
                  const SizedBox(height: 24),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  if (_reply.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SelectableText(
                      _reply,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 17,
                        height: 1.42,
                      ),
                    ),
                    if (!busy && !listening)
                      IconButton(
                        tooltip: speaking ? 'Stop reading' : 'Read reply aloud',
                        icon: Icon(
                          speaking
                              ? Icons.stop_rounded
                              : Icons.volume_up_outlined,
                        ),
                        onPressed: () => voice.read(_reply),
                      ),
                  ],
                  if (session.error != null)
                    Text(
                      session.error!,
                      style: TextStyle(color: colors.error),
                      textAlign: TextAlign.center,
                    ),
                ],
              ),
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(18, 8, 18, 20),
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: colors.outlineVariant, width: .6),
          ),
          child: Row(
            children: [
              IconButton.filled(
                tooltip: listening ? 'Stop dictation' : 'Dictate message',
                style: IconButton.styleFrom(
                  backgroundColor: listening ? colors.error : _blue,
                  foregroundColor: Colors.white,
                ),
                onPressed: busy
                    ? null
                    : () {
                        FocusScope.of(context).unfocus();
                        voice.dictate(_draft);
                      },
                icon: Icon(
                  listening ? Icons.stop_rounded : Icons.mic_none_rounded,
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _draft,
                  minLines: 1,
                  maxLines: 3,
                  readOnly: busy || listening,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    hintText: 'Your message',
                    contentPadding: EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ),
              IconButton.filled(
                tooltip: busy ? 'Stop response' : 'Send message',
                onPressed: busy
                    ? () {
                        unawaited(voice.stop());
                        session.stop();
                      }
                    : listening ||
                          selected == null ||
                          _draft.text.trim().isEmpty
                    ? null
                    : _submit,
                icon: Icon(
                  busy ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SessionStats extends StatefulWidget {
  const _SessionStats({
    required this.turnCount,
    required this.startTime,
    required this.colors,
  });
  final int turnCount;
  final DateTime startTime;
  final ColorScheme colors;

  @override
  State<_SessionStats> createState() => _SessionStatsState();
}

class _SessionStatsState extends State<_SessionStats> {
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes;
    final seconds = d.inSeconds % 60;
    if (minutes == 0) return '${seconds}s';
    return '${minutes}m ${seconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final duration = DateTime.now().difference(widget.startTime);
    final exchanges = (widget.turnCount / 2).ceil();
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: widget.colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_outlined,
              size: 16,
              color: widget.colors.onSurface.withValues(alpha: .6),
            ),
            const SizedBox(width: 6),
            Text(
              '$exchanges ${exchanges == 1 ? 'exchange' : 'exchanges'}',
              style: TextStyle(
                fontSize: 13,
                color: widget.colors.onSurface.withValues(alpha: .7),
              ),
            ),
            const SizedBox(width: 16),
            Icon(
              Icons.timer_outlined,
              size: 16,
              color: widget.colors.onSurface.withValues(alpha: .6),
            ),
            const SizedBox(width: 6),
            Text(
              _formatDuration(duration),
              style: TextStyle(
                fontSize: 13,
                color: widget.colors.onSurface.withValues(alpha: .7),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// End-of-session summary dialog with optional rating.
class VoiceSessionSummary extends StatefulWidget {
  const VoiceSessionSummary({
    super.key,
    required this.duration,
    required this.exchanges,
  });
  final Duration duration;
  final int exchanges;

  @override
  State<VoiceSessionSummary> createState() => _VoiceSessionSummaryState();
}

class _VoiceSessionSummaryState extends State<VoiceSessionSummary> {
  int? _rating;

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes;
    final seconds = d.inSeconds % 60;
    if (minutes == 0) return '$seconds seconds';
    if (seconds == 0) return '$minutes ${minutes == 1 ? 'minute' : 'minutes'}';
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Voice session ended'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.timer_outlined, size: 20, color: colors.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(_formatDuration(widget.duration)),
              const SizedBox(width: 24),
              Icon(Icons.chat_outlined, size: 20, color: colors.onSurfaceVariant),
              const SizedBox(width: 8),
              Text('${widget.exchanges} ${widget.exchanges == 1 ? 'exchange' : 'exchanges'}'),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            'How was this session?',
            style: TextStyle(
              fontSize: 14,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  icon: Icon(
                    i <= (_rating ?? 0) ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: i <= (_rating ?? 0) ? Colors.amber : colors.outlineVariant,
                    size: 32,
                  ),
                  onPressed: () => setState(() => _rating = _rating == i ? null : i),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _rating),
          child: Text(_rating == null ? 'Skip' : 'Done'),
        ),
      ],
    );
  }
}
