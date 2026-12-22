import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

/// One occurrence of the find query inside a message's source text.
@immutable
class FindMatch {
  const FindMatch(this.message, this.start, this.end);
  final int message, start, end;

  @override
  bool operator ==(Object other) =>
      other is FindMatch &&
      other.message == message &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(message, start, end);

  @override
  String toString() => 'FindMatch($message, $start, $end)';
}

/// Case-insensitive, non-overlapping matches in conversation order.
List<FindMatch> findMatches(List<Map<String, dynamic>> turns, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final found = <FindMatch>[];
  for (var i = 0; i < turns.length; i++) {
    final text = (turns[i]['text'] as String? ?? '').toLowerCase();
    for (
      var at = text.indexOf(q);
      at >= 0;
      at = text.indexOf(q, at + q.length)
    ) {
      found.add(FindMatch(i, at, at + q.length));
    }
  }
  return found;
}

// Private-use code points that never appear in model output in practice.
const _open = '\uE000', _close = '\uE001';

/// Wraps [start, end) of [markdown] in markers that [findMarkSyntax] renders as
/// a highlight. Code spans, fenced code and link destinations are left
/// untouched so the markers never show up literally or break a URL; such a
/// match is still navigable, only not tinted.
String markFindMatch(String markdown, int start, int end) {
  if (start < 0 || end > markdown.length || start >= end) return markdown;
  final protected = RegExp(
    r'```[\s\S]*?(```|$)|~~~[\s\S]*?(~~~|$)|`[^`\n]*`|\]\([^)\s]*\)',
  );
  for (final m in protected.allMatches(markdown)) {
    if (start < m.end && end > m.start) return markdown;
  }
  final inner = markdown.substring(start, end);
  // A match spanning a line break or an emphasis delimiter would split the
  // inline parse; highlighting is skipped rather than corrupting formatting.
  if (inner.contains('\n') || RegExp(r'[*_~`\[\]]').hasMatch(inner)) {
    return markdown;
  }
  return '${markdown.substring(0, start)}$_open$inner$_close'
      '${markdown.substring(end)}';
}

class _FindMarkSyntax extends md.InlineSyntax {
  _FindMarkSyntax() : super('$_open([^$_close]+)$_close');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('findmark', match[1]!));
    return true;
  }
}

final findMarkSyntax = _FindMarkSyntax();

/// The highlight colour from the reference (048): warm yellow behind the
/// current match, readable in both themes.
Color findMarkColor(Brightness b) =>
    b == Brightness.dark ? const Color(0xffb8902a) : const Color(0xfff7d774);

class FindMarkBuilder extends MarkdownElementBuilder {
  FindMarkBuilder(this.brightness);
  final Brightness brightness;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => Text.rich(
    TextSpan(
      text: element.textContent,
      style: (parentStyle ?? const TextStyle()).copyWith(
        backgroundColor: findMarkColor(brightness),
        color: brightness == Brightness.dark ? Colors.white : Colors.black,
      ),
    ),
  );
}

/// Plain text (user bubbles) with the current match highlighted.
TextSpan highlightPlain(
  String text,
  int start,
  int end,
  TextStyle style,
  Brightness brightness,
) {
  if (start < 0 || end > text.length || start >= end) {
    return TextSpan(text: text, style: style);
  }
  return TextSpan(
    style: style,
    children: [
      TextSpan(text: text.substring(0, start)),
      TextSpan(
        text: text.substring(start, end),
        style: TextStyle(
          backgroundColor: findMarkColor(brightness),
          color: brightness == Brightness.dark ? Colors.white : Colors.black,
        ),
      ),
      TextSpan(text: text.substring(end)),
    ],
  );
}
