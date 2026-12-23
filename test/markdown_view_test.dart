import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oakai/account.dart' show appVersion;
import 'package:oakai/chat.dart' show WaitingForReply;
import 'package:oakai/main.dart';
import 'package:oakai/markdown_view.dart';

const sample = '''
# Heading one
###### Heading six
Body with **bold**, *italic*, `inline code` and [a link](https://example.com).

> A quoted line

- bullet
- [x] done

| Name | A considerably longer heading | Third column | Fourth column |
| --- | --- | --- | --- |
| cell | some prose in a cell that is long enough to need wrapping | c | d |

```python
def greet(name):  # say hello
    return "hello" + name * 42  # a deliberately long line that cannot fit on a phone
```
''';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

void main() {
  for (final brightness in Brightness.values) {
    final theme = oakaiTheme(brightness);
    final colors = theme.colorScheme;

    testWidgets('all Markdown text is readable in ${brightness.name}', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(320, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: MarkdownBody(
                data: sample,
                selectable: true,
                styleSheet: oakaiMarkdownStyle(colors),
                builders: {
                  'pre': CodeBlockBuilder(colors: colors, notice: (_) {}),
                },
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('python'), findsOneWidget);

      var checked = 0;
      for (final e in tester.renderObjectList(find.byType(EditableText)).indexed) {
        final editable = tester
            .widgetList<EditableText>(find.byType(EditableText))
            .elementAt(e.$1);
        final context = tester.element(find.byType(EditableText).at(e.$1));
        final span = editable.controller.buildTextSpan(
          context: context,
          style: editable.style,
          withComposing: false,
        );
        void walk(InlineSpan s, TextStyle parent) {
          if (s is! TextSpan) return;
          final style = parent.merge(s.style);
          if ((s.text ?? '').trim().isNotEmpty) {
            checked++;
            // Text sits on the page or on the tinted code/table surface.
            for (final ground in [colors.surface, colors.surfaceContainer]) {
              expect(
                contrast(style.color!, ground),
                greaterThanOrEqualTo(4.5),
                reason: '"${s.text}" ${style.color} on $ground',
              );
            }
          }
          for (final child in s.children ?? const <InlineSpan>[]) {
            walk(child, style);
          }
        }

        walk(span, const TextStyle());
      }
      expect(checked, greaterThan(15));
    });
  }

  test('highlighting never changes the code', () {
    const code = 'final x = "a // b"; // note\n/* c */ return 3.5;';
    for (final lang in ['dart', 'python', 'sql', 'html', '', 'zig']) {
      final spans = highlightCode(code, lang, Brightness.dark);
      expect(spans.map((s) => s.text).join(), code);
    }
    final comment = highlightCode(code, 'dart', Brightness.dark)
        .where((s) => s.text == '// note');
    expect(comment.single.style, isNotNull);
  });

  testWidgets('waiting for a local model explains the delay', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: WaitingForReply(local: true, thinking: false)),
    );
    expect(find.text('Waiting for a reply…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    expect(find.textContaining('Loading the model'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('the version in Settings matches the build', () {
    final version = RegExp(r'^version: ([\d.]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    expect(appVersion, version);
  });
}
