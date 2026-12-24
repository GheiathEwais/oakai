import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oakai/session.dart';
import 'package:oakai/voice.dart';

class _Ear implements VoiceEar {
  int opened = 0, cancelled = 0, finished = 0;
  bool open = false;
  late ValueChanged<String> words;
  late void Function({String? problem}) end;

  @override
  Future<void> listen({
    required ValueChanged<String> onWords,
    required void Function({String? problem}) onEnd,
  }) async {
    expectSync(open, isFalse, reason: 'one microphone at a time');
    opened++;
    open = true;
    words = onWords;
    end = ({problem}) {
      open = false;
      onEnd(problem: problem);
    };
  }

  void hear(String text) {
    words(text);
    end();
  }

  @override
  Future<void> finish() async {
    finished++;
    end();
  }

  @override
  Future<void> cancel() async {
    cancelled++;
    open = false;
  }
}

class _Mouth implements VoiceMouth {
  _Mouth(this.ear);
  final _Ear ear;
  final said = <String>[];
  Completer<void>? clip;

  @override
  Future<void> say(String text) {
    expectSync(ear.open, isFalse, reason: 'never listens while speaking');
    said.add(text);
    return (clip = Completer<void>()).future;
  }

  void finish() => clip!.complete();

  @override
  Future<void> stop() async {
    if (clip?.isCompleted == false) clip!.complete();
  }
}

class _Brain implements VoiceBrain {
  final asked = <String>[];
  int stops = 0;
  late ValueChanged<String> stream;
  late Completer<({String reply, String? error})> answer;

  @override
  Future<({String reply, String? error})> send(
    String text,
    ValueChanged<String> onReply,
  ) {
    asked.add(text);
    stream = onReply;
    return (answer = Completer()).future;
  }

  void reply(String text, {String? error}) =>
      answer.complete((reply: text, error: error));

  @override
  void stop() => stops++;
}

class _FakeSession extends ChangeNotifier implements Session {
  @override
  List<Data> turns = [];
  @override
  bool sending = false;
  @override
  String? error;
  @override
  Choice? selected = const Choice('lm', 'm', 'Local', 'LM Studio', true);
  bool stopped = false;
  final gate = Completer<void>();

  @override
  void stop() => stopped = true;

  @override
  Future<bool> send(
    String text, {
    int? retryFrom,
    List<Data> files = const [],
    List<Data> pictures = const [],
  }) async {
    sending = true;
    stopped = false;
    final reply = {'role': 'assistant', 'text': ''};
    turns = [
      ...turns,
      {'role': 'user', 'text': text},
      reply,
    ];
    notifyListeners();
    reply['text'] = 'One.';
    notifyListeners();
    await gate.future;
    reply['text'] = 'One. Two.';
    sending = false;
    notifyListeners();
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late _Ear ear;
  late _Mouth mouth;
  late _Brain brain;
  late VoiceConversation talk;

  void build() {
    ear = _Ear();
    mouth = _Mouth(ear);
    brain = _Brain();
    talk = VoiceConversation(ear: ear, mouth: mouth, brain: brain);
  }

  const settle = Duration(seconds: 1);

  group('conversation', () {
    testWidgets('sends, speaks and listens again without a tap', (t) async {
      build();
      await talk.start();
      for (var i = 1; i <= 3; i++) {
        expect(talk.phase, VoicePhase.listening);
        ear.hear('question $i');
        await t.pump();
        expect(talk.phase, VoicePhase.thinking);
        brain.reply('Answer $i.');
        await t.pump();
        expect(talk.phase, VoicePhase.speaking);
        expect(mouth.said.last, 'Answer $i.');
        mouth.finish();
        await t.pump(settle);
        expect(ear.opened, i + 1);
        expect(talk.exchanges, i);
      }
      expect(brain.asked, ['question 1', 'question 2', 'question 3']);
      talk.dispose();
    });

    testWidgets('speaks each sentence once while the reply streams', (t) async {
      build();
      await talk.start();
      ear.hear('hi');
      await t.pump();
      brain.stream('First one. Sec');
      await t.pump();
      expect(mouth.said, ['First one.']);
      brain.stream('First one. Second one. Third');
      mouth.finish();
      await t.pump();
      expect(mouth.said, ['First one.', 'Second one.']);
      mouth.finish();
      await t.pump();
      expect(talk.phase, VoicePhase.thinking);
      expect(ear.opened, 1, reason: 'the reply is not finished');
      brain.reply('First one. Second one. Third');
      await t.pump();
      expect(mouth.said.last, 'Third');
      mouth.finish();
      await t.pump(settle);
      expect(ear.opened, 2);
      talk.dispose();
    });

    testWidgets('a tap interrupts speech and ignores the old reply', (t) async {
      build();
      await talk.start();
      ear.hear('hi');
      await t.pump();
      brain.stream('Long story. ');
      await t.pump();
      final old = brain.answer;
      final oldStream = brain.stream;
      await talk.tap();
      expect(brain.stops, 1);
      expect(talk.phase, VoicePhase.listening);
      expect(ear.opened, 2);
      ear.hear('new');
      await t.pump();
      expect(brain.asked, ['hi'], reason: 'the old send is still closing');
      oldStream('Long story. More. ');
      old.complete((reply: 'Long story. More.', error: null));
      await t.pump();
      expect(brain.asked, ['hi', 'new']);
      expect(mouth.said, ['Long story.']);
      expect(talk.exchanges, 0);
      brain.reply('Fresh.');
      await t.pump();
      expect(mouth.said.last, 'Fresh.');
      talk.dispose();
    });

    testWidgets('a tap interrupts a pending reply', (t) async {
      build();
      await talk.start();
      ear.hear('hi');
      await t.pump();
      await talk.tap();
      expect(brain.stops, 1);
      expect(ear.opened, 2);
      talk.dispose();
    });

    testWidgets('a tap while speaking up sends only when there are words', (
      t,
    ) async {
      build();
      await talk.start();
      await talk.tap();
      expect(ear.finished, 0);
      ear.words('hello');
      expect(talk.hearing, isTrue);
      await talk.tap();
      await t.pump();
      expect(brain.asked, ['hello']);
      talk.dispose();
    });

    testWidgets('mute closes the mic and lets a reply finish', (t) async {
      build();
      await talk.start();
      await talk.toggleMute();
      expect(talk.phase, VoicePhase.muted);
      expect(ear.open, isFalse);
      await talk.toggleMute();
      expect(ear.opened, 2);
      ear.hear('hi');
      await t.pump();
      brain.reply('Yes.');
      await t.pump();
      await talk.toggleMute();
      expect(talk.phase, VoicePhase.speaking);
      mouth.finish();
      await t.pump(settle);
      expect(talk.phase, VoicePhase.muted);
      expect(ear.opened, 2);
      await talk.tap();
      expect(talk.muted, isFalse);
      expect(ear.opened, 3);
      talk.dispose();
    });

    testWidgets('silence backs off, then rests until a tap', (t) async {
      build();
      await talk.start();
      ear.end();
      await t.pump(const Duration(milliseconds: 500));
      expect(ear.opened, 1);
      await t.pump(const Duration(milliseconds: 200));
      expect(ear.opened, 2);
      ear.end();
      await t.pump(const Duration(milliseconds: 1300));
      expect(ear.opened, 3);
      ear.end();
      await t.pump(const Duration(minutes: 5));
      expect(ear.opened, 3);
      expect(talk.phase, VoicePhase.paused);
      expect(talk.problem, isNull);
      await talk.tap();
      expect(ear.opened, 4);
      talk.dispose();
    });

    testWidgets('mic and reply errors pause with a reason', (t) async {
      build();
      await talk.start();
      ear.end(problem: 'No mic.');
      await t.pump(settle);
      expect((talk.phase, talk.problem), (VoicePhase.paused, 'No mic.'));
      await talk.tap();
      expect(talk.problem, isNull);
      ear.hear('hi');
      await t.pump();
      brain.reply('', error: 'Offline.');
      await t.pump(settle);
      expect((talk.phase, talk.problem), (VoicePhase.paused, 'Offline.'));
      expect(ear.opened, 2);
      await talk.tap();
      ear.hear('hi');
      await t.pump();
      brain.reply('Yes.');
      await t.pump();
      mouth.clip!.completeError(const OakError('No voice.'));
      await t.pump(settle);
      expect((talk.phase, talk.problem), (VoicePhase.paused, 'No voice.'));
      talk.dispose();
    });

    testWidgets('a reply with only code still says something', (t) async {
      build();
      await talk.start();
      ear.hear('code');
      await t.pump();
      brain.reply('```\nx = 1\n```');
      await t.pump();
      expect(mouth.said, ['The reply is in the chat.']);
      talk.dispose();
    });

    for (final phase in [
      VoicePhase.listening,
      VoicePhase.thinking,
      VoicePhase.speaking,
      VoicePhase.muted,
      VoicePhase.paused,
    ]) {
      testWidgets('ending while ${phase.name} stops for good', (t) async {
        build();
        await talk.start();
        if (phase == VoicePhase.thinking || phase == VoicePhase.speaking) {
          ear.hear('hi');
          await t.pump();
        }
        if (phase == VoicePhase.speaking) {
          brain.stream('Yes. ');
          await t.pump();
        }
        if (phase == VoicePhase.muted) await talk.toggleMute();
        if (phase == VoicePhase.paused) await talk.pause();
        expect(talk.phase, phase);
        final opened = ear.opened, said = mouth.said.length;
        await talk.end();
        // Everything still in flight arrives late.
        ear.words('late');
        ear.end();
        if (brain.asked.isNotEmpty) brain.reply('Yes. Late.');
        await talk.tap();
        await talk.toggleMute();
        await t.pump(const Duration(minutes: 1));
        expect(talk.phase, VoicePhase.ended);
        expect(ear.open, isFalse);
        expect((ear.opened, mouth.said.length), (opened, said));
        talk.dispose();
      });
    }
  });

  group('screen', () {
    Future<void> open(
      WidgetTester t, {
      Size size = const Size(400, 800),
      double text = 1,
      Brightness brightness = Brightness.light,
    }) async {
      build();
      addTearDown(talk.dispose);
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        VoiceConversationView(conversation: talk, title: 'M'),
                  ),
                ),
                child: const Text('Home'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Home'));
      await t.pumpAndSettle();
      await talk.start();
      await t.pump();
    }

    testWidgets('close shows one summary, then leaves once', (t) async {
      await open(t);
      ear.hear('hi');
      await t.pump();
      brain.reply('Yes.');
      await t.pump();
      await t.tap(find.byTooltip('End voice'));
      await t.tap(find.byTooltip('End voice'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.text('Voice session ended'), findsOneWidget);
      expect(find.textContaining('1 reply'), findsOneWidget);
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(talk.phase, VoicePhase.ended);
    });

    testWidgets('back without a reply leaves with no summary', (t) async {
      await open(t);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Voice session ended'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('leaving the app pauses', (t) async {
      await open(t);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await t.pump();
      expect(talk.phase, VoicePhase.paused);
      expect(ear.open, isFalse);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    for (final brightness in Brightness.values) {
      testWidgets('fits a small ${brightness.name} screen at 200% text', (
        t,
      ) async {
        await open(
          t,
          size: const Size(320, 480),
          text: 2,
          brightness: brightness,
        );
        ear.hear('A fairly long question about something ' * 4);
        await t.pump();
        brain.reply('${'A long answer that keeps going ' * 12}.');
        await t.pump();
        expect(t.takeException(), isNull);
        expect(find.byTooltip('End voice').hitTestable(), findsOneWidget);
        expect(find.byTooltip('Mute').hitTestable(), findsOneWidget);
        await expectLater(t, meetsGuideline(textContrastGuideline));
      });
    }
  });

  group('speakable', () {
    test('drops Markdown, code and reasoning', () {
      expect(
        speakable(
          '<think>Hmm. Secret.</think># Title\n'
          'Use **bold. Really** and `code`, see [docs](https://a.b/c.d).\n'
          '- Item one\n'
          '1. First. Then more\n'
          '```dart\nvoid main() {}\n```\n'
          '| A | B |\n|---|---|\n| 1 | 2 |\n'
          'snake_case stays, 3.5 too.',
        ),
        [
          'Title',
          'Use bold.',
          'Really and code, see docs.',
          'Item one',
          '1. First.',
          'Then more',
          'A , B',
          '1 , 2',
          'snake_case stays, 3.5 too.',
        ],
      );
      expect(speakable('<think>still going. on'), isEmpty);
      expect(speakable('你好。再见。'), ['你好。', '再见。']);
    });

    test('a growing reply never changes earlier sentences', () {
      const text =
          '<think>a. b</think>Dr. Who said "hi." Then **x. y** left!\n\n'
          '```py\nprint("a. b")\n```\n| a. b | c |\n1. One. Two\nEnd';
      final whole = speakable(text);
      for (var i = 0; i <= text.length; i++) {
        final part = speakable(text.substring(0, i), done: false);
        expect(part, whole.take(part.length), reason: 'at $i');
      }
    });
  });

  test('1.0x is the normal rate on every platform', () {
    expect(deviceSpeechRate(1, web: false), .5);
    expect(deviceSpeechRate(1, web: true), 1);
    expect(deviceSpeechRate(2, web: false), 1);
  });

  group('session brain', () {
    test('streams the reply from the chat', () async {
      final s = _FakeSession();
      final seen = <String>[];
      final result = SessionBrain(s).send('hi', seen.add);
      s.gate.complete();
      expect((await result).reply, 'One. Two.');
      expect(seen, ['One.', 'One. Two.']);
    });

    test('stop reaches a send that has just begun', () async {
      final s = _FakeSession();
      final brain = SessionBrain(s);
      final result = brain.send('hi', (_) => brain.stop());
      expect(s.stopped, isTrue);
      s.gate.complete();
      expect((await result).error, isNull);
    });

    test('never talks over another reply', () async {
      final s = _FakeSession()..sending = true;
      expect((await SessionBrain(s).send('hi', (_) {})).error, isNotNull);
      expect(s.turns, isEmpty);
    });
  });

  group('device voice', () {
    const channel = MethodChannel('flutter_tts');
    final calls = <MethodCall>[];
    final errors = <String>[];
    late VoiceController voice;

    Future<void> event(WidgetTester t, String method) async {
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter_tts',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, true)),
        (_) {},
      );
      await t.pump();
    }

    void setup(WidgetTester t) {
      calls.clear();
      errors.clear();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return call.method == 'getVoices' ? [] : 1;
      });
      voice = VoiceController(onError: errors.add);
    }

    Object? last(String method) =>
        calls.lastWhere((c) => c.method == method).arguments;

    testWidgets('reads at normal speed and sends plain text', (t) async {
      setup(t);
      await voice.read('**Hello** there.');
      expect(last('setSpeechRate'), .5);
      expect(last('speak'), 'Hello there.');
      await voice.setSpeed(1.5);
      expect(last('setSpeechRate'), .75);
      await event(t, 'speak.onStart');
      await event(t, 'speak.onComplete');
      expect(voice.speaking, isFalse);
      voice.dispose();
    });

    testWidgets('resume continues the paused text', (t) async {
      setup(t);
      await voice.read('Hello there.');
      await event(t, 'speak.onStart');
      await voice.pause();
      await event(t, 'speak.onPause');
      await t.pump(const Duration(minutes: 1));
      expect((voice.speaking, voice.paused), (true, true));
      await voice.resume();
      expect(calls.where((c) => c.method == 'speak'), hasLength(2));
      expect(last('speak'), 'Hello there.');
      await event(t, 'speak.onContinue');
      await t.pump(const Duration(minutes: 1));
      expect((voice.speaking, voice.paused), (true, false));
      await event(t, 'speak.onComplete');
      expect(voice.speaking, isFalse);
      expect(errors, isEmpty);
      voice.dispose();
    });

    testWidgets('system default clears a chosen voice', (t) async {
      setup(t);
      voice
        ..deviceVoiceName = 'v'
        ..deviceVoiceLocale = 'en-US';
      await voice.read('Hi.');
      expect(last('setVoice'), {'name': 'v', 'locale': 'en-US'});
      await voice.stop();
      voice
        ..deviceVoiceName = ''
        ..deviceVoiceLocale = null;
      await voice.read('Hi.');
      expect(calls.where((c) => c.method == 'clearVoice'), hasLength(1));
      await voice.stop();
      voice.dispose();
    });

    testWidgets('listing voices keeps completion events working', (t) async {
      setup(t);
      await VoiceController.getDeviceVoices();
      await voice.read('Hi.');
      await event(t, 'speak.onStart');
      await event(t, 'speak.onComplete');
      expect(voice.speaking, isFalse);
      voice.dispose();
    });

    testWidgets('say completes, stops, and throws when silent', (t) async {
      setup(t);
      var done = false;
      unawaited(voice.say('Hi.').then((_) => done = true));
      await t.pump();
      expect(done, isFalse);
      await event(t, 'speak.onStart');
      await event(t, 'speak.onComplete');
      expect(done, isTrue);

      done = false;
      unawaited(voice.say('Hi.').then((_) => done = true));
      await t.pump();
      await voice.stop();
      await t.pump();
      expect(done, isTrue);

      Object? problem;
      unawaited(voice.say('Hi.').catchError((Object e) => problem = e));
      await t.pump(const Duration(seconds: 13));
      expect(problem, isA<OakError>());
      expect(errors, isEmpty);
      voice.dispose();
    });
  });
}
