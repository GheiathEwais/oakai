import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:oakai/find_in_chat.dart';

void main() {
  final turns = [
    {'role': 'user', 'text': 'Give me a mocha recipe'},
    {
      'role': 'assistant',
      'text': 'A **Mocha** is espresso.\n\nMOCHA tips: mochamocha',
    },
  ];

  group('findMatches', () {
    test('is case-insensitive, ordered and non-overlapping', () {
      expect(findMatches(turns, 'mocha'), const [
        FindMatch(0, 10, 15),
        FindMatch(1, 4, 9),
        FindMatch(1, 26, 31),
        FindMatch(1, 38, 43),
        FindMatch(1, 43, 48),
      ]);
    });

    test('blank queries and absent text find nothing', () {
      expect(findMatches(turns, '   '), isEmpty);
      expect(findMatches(turns, 'latte'), isEmpty);
      expect(
        findMatches([
          {'role': 'assistant'},
        ], 'a'),
        isEmpty,
      );
    });
  });

  group('markFindMatch', () {
    String html(String s) =>
        md.markdownToHtml(s, inlineSyntaxes: [findMarkSyntax]);

    test('highlights inside emphasis without breaking it', () {
      const text = 'A **Mocha** is espresso.';
      expect(
        html(markFindMatch(text, 4, 9)),
        '<p>A <strong><findmark>Mocha</findmark></strong> is espresso.</p>\n',
      );
    });

    test('leaves code, fences and link targets untouched', () {
      const code = 'Run `mocha --watch` now';
      expect(markFindMatch(code, 5, 10), code);
      const fence = '```\nmocha\n```';
      expect(markFindMatch(fence, 4, 9), fence);
      const link = '[recipe](https://x.test/mocha)';
      expect(markFindMatch(link, 24, 29), link);
    });

    test('link text and plain prose are highlighted', () {
      const link = '[mocha](https://x.test/a)';
      expect(
        html(markFindMatch(link, 1, 6)),
        contains('<findmark>mocha</findmark>'),
      );
    });

    test('rejects ranges that would split formatting or lines', () {
      const text = 'one **two** three';
      expect(markFindMatch(text, 2, 7), text);
      expect(markFindMatch('a\nb', 0, 3), 'a\nb');
      expect(markFindMatch('abc', 2, 9), 'abc');
    });
  });
}
