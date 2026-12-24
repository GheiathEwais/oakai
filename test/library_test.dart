import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oakai/history_search.dart';
import 'package:oakai/live_voice.dart';
import 'package:oakai/notes_editor.dart';
import 'package:oakai/session.dart';

class _Session extends ChangeNotifier implements Session {
  @override
  bool libraryGridView = false;
  @override
  bool loading = false;
  @override
  List<Data> turns = [];
  @override
  List<Data> folders = [
    {'id': 'f', 'name': 'Work'},
  ];
  @override
  List<Data> notes = [
    {'id': 'n', 'title': 'Plan', 'content': 'Steps', 'folderId': null},
  ];
  @override
  List<Data> get chats => [
    {
      'id': 'c',
      'title': 'Chat',
      'updated': 1,
      'messages': [
        {
          'role': 'user',
          'text': 'Read this',
          'files': [
            {'name': 'report.txt', 'text': 'Body'},
          ],
        },
      ],
    },
  ];
  @override
  Choice? selected = const Choice('lm', 'm', 'Local', 'LM Studio', true);
  @override
  Stream<String> ask(Choice model, String prompt) => Stream.value('Improved');

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  testWidgets('library list view shows items and can be closed', (t) async {
    await t.pumpWidget(
      MaterialApp(home: HistorySearch(session: _Session(), library: true)),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('Work'), findsOneWidget);
    expect(find.textContaining('Plan'), findsOneWidget);
    expect(find.textContaining('report.txt'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Note: Plan')), findsOneWidget);
  });

  testWidgets('a folder does not list documents from chats', (t) async {
    await t.pumpWidget(
      MaterialApp(home: HistorySearch(session: _Session(), library: true)),
    );
    await t.pump();
    await t.tap(find.text('Work'));
    await t.pump();
    expect(find.textContaining('report.txt'), findsNothing);
  });

  testWidgets('notes undo typing and accepted revisions', (t) async {
    await t.pumpWidget(MaterialApp(home: NotesEditor(session: _Session())));
    final body = find.byType(TextField).last;
    String text() => t.widget<TextField>(body).controller!.text;
    await t.enterText(body, 'Draft');
    await t.pump();
    await t.tap(find.byTooltip('AI revision'));
    await t.pumpAndSettle();
    await t.tap(find.text('Accept'));
    await t.pumpAndSettle();
    expect(text(), 'Improved');
    await t.tap(find.byTooltip('Undo'));
    await t.pump();
    expect(text(), 'Draft');
    await t.tap(find.byTooltip('Redo'));
    await t.pump();
    expect(text(), 'Improved');
    await t.tap(find.byTooltip('Undo'));
    await t.pump();
    await t.tap(find.byTooltip('Undo'));
    await t.pump();
    expect(text(), '');
  });

  test('live transcripts use the GPT-Live event names', () {
    expect(
      liveTranscript({'type': 'session.output_transcript.delta', 'delta': 'Hi'}),
      (user: false, text: 'Hi'),
    );
    expect(
      liveTranscript({'type': 'session.input_transcript.delta', 'delta': 'Yo'}),
      (user: true, text: 'Yo'),
    );
    expect(liveTranscript({'type': 'session.started'}), isNull);
  });

  test('late punctuation joins its own speaker in a live transcript', () {
    final t = LiveTranscript();
    for (final (user, text) in [
      (true, ' Hello'),
      (true, ' .'),
      (true, ' What is the capital of France'),
      (false, ' Paris'),
      (true, '?'),
      (true, ' '),
      (false, '.'),
      (true, ' Thanks'),
    ]) {
      t.add(user: user, text: text);
    }
    expect(
      '$t',
      'You: Hello. What is the capital of France?\n\nOakai: Paris.\n\nYou: Thanks',
    );
  });
}
