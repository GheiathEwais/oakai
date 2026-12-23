import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

/// Sizes columns to their content up to a cap, so prose cells wrap. Being an
/// [IntrinsicColumnWidth] also makes the Markdown package scroll wide tables.
class CappedColumnWidth extends IntrinsicColumnWidth {
  const CappedColumnWidth([this.cap = 260]);
  final double cap;

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      math.max(
        super.minIntrinsicWidth(cells, containerWidth),
        math.min(super.maxIntrinsicWidth(cells, containerWidth), cap),
      );
}

/// One Markdown style for every screen. Each text role gets an explicit
/// colour so none falls back to a package default in dark mode.
MarkdownStyleSheet oakaiMarkdownStyle(ColorScheme colors) {
  final body = TextStyle(
    fontSize: 17,
    height: 1.48,
    letterSpacing: -.15,
    color: colors.onSurface,
  );
  TextStyle heading(double size) => TextStyle(
    fontSize: size,
    height: 1.3,
    fontWeight: FontWeight.w600,
    color: colors.onSurface,
  );
  final cell = body.copyWith(fontSize: 15, height: 1.4);
  return MarkdownStyleSheet(
    p: body,
    a: TextStyle(
      color: colors.brightness == Brightness.dark
          ? const Color(0xff7ab4ff)
          : const Color(0xff0a5fd0),
    ),
    h1: heading(23),
    h2: heading(20),
    h3: heading(18),
    h4: heading(17),
    h5: heading(16),
    h6: heading(15),
    em: const TextStyle(fontStyle: FontStyle.italic),
    strong: const TextStyle(fontWeight: FontWeight.w600),
    blockSpacing: 14,
    listIndent: 23,
    listBullet: body,
    checkbox: body,
    img: body,
    code: TextStyle(
      fontFamily: 'monospace',
      fontSize: 14,
      color: colors.onSurface,
      backgroundColor: colors.surfaceContainer,
    ),
    codeblockPadding: const EdgeInsets.all(12),
    codeblockDecoration: BoxDecoration(
      color: colors.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
    ),
    blockquote: body.copyWith(color: colors.onSurfaceVariant),
    blockquotePadding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
    blockquoteDecoration: BoxDecoration(
      border: Border(left: BorderSide(color: colors.outline, width: 3)),
    ),
    tableHead: cell.copyWith(fontWeight: FontWeight.w600),
    tableBody: cell,
    tableHeadAlign: TextAlign.start,
    tableColumnWidth: const CappedColumnWidth(),
    tableBorder: TableBorder.all(
      color: colors.outlineVariant,
      borderRadius: BorderRadius.circular(10),
    ),
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    tableHeadCellsDecoration: BoxDecoration(color: colors.surfaceContainer),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: colors.outlineVariant)),
    ),
  );
}

/// The fence language is on the inner `code` element, not on `pre`.
String fenceLanguage(md.Element pre) {
  for (final child in pre.children ?? const <md.Node>[]) {
    if (child is md.Element) {
      final value = child.attributes['class'] ?? '';
      if (value.startsWith('language-')) return value.substring(9);
    }
  }
  return '';
}

const _keywords =
    'abstract|and|as|assert|async|await|break|case|catch|class|const|continue|'
    'def|default|del|do|elif|else|enum|except|export|extends|false|False|final|'
    'finally|fn|for|from|func|function|if|implements|import|in|interface|is|'
    'lambda|let|match|mut|new|nil|None|not|null|or|package|pass|private|'
    'protected|pub|public|raise|return|self|static|struct|super|switch|this|'
    'throw|throws|true|True|try|type|typedef|use|val|var|void|while|with|yield|'
    'SELECT|FROM|WHERE|INSERT|INTO|UPDATE|DELETE|JOIN|ON|GROUP|ORDER|BY|CREATE|'
    'TABLE|VALUES|SET|AND|OR|NOT|NULL|LIMIT';

const _hashComments = {
  'python', 'py', 'bash', 'sh', 'shell', 'zsh', 'yaml', 'yml', 'ruby', 'rb', //
  'toml', 'r', 'dockerfile', 'makefile', 'perl', 'ini', 'powershell', 'ps1',
};
const _plain = {'', 'text', 'txt', 'plaintext', 'markdown', 'md', 'diff'};

/// Lightweight colouring for common languages. The spans always join back to
/// exactly [code].
List<TextSpan> highlightCode(
  String code,
  String language,
  Brightness brightness,
) {
  final lang = language.toLowerCase();
  // Colouring very long blocks on every streamed chunk would stutter.
  if (_plain.contains(lang) || code.length > 20000) {
    return [TextSpan(text: code)];
  }
  final dark = brightness == Brightness.dark;
  final comment = _hashComments.contains(lang)
      ? r'#[^\n]*'
      : lang == 'sql' || lang == 'lua'
      ? r'--[^\n]*'
      : lang == 'html' || lang == 'xml'
      ? r'<!--[\s\S]*?-->'
      : r'//[^\n]*|/\*[\s\S]*?\*/';
  final tokens = RegExp(
    '(?<c>$comment)'
    r'''|(?<s>"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)'''
    r'|(?<n>\b\d[\w.]*\b)'
    '|(?<k>\\b(?:$_keywords)\\b)',
  );
  final styles = {
    'c': TextStyle(
      color: dark ? const Color(0xff9aa79a) : const Color(0xff56635a),
    ),
    's': TextStyle(
      color: dark ? const Color(0xff9ed99a) : const Color(0xff1c6b2c),
    ),
    'n': TextStyle(
      color: dark ? const Color(0xfff2b37a) : const Color(0xff9a4600),
    ),
    'k': TextStyle(
      color: dark ? const Color(0xffa9b8ff) : const Color(0xff4338b8),
    ),
  };
  final spans = <TextSpan>[];
  var at = 0;
  for (final m in tokens.allMatches(code)) {
    if (m.start > at) spans.add(TextSpan(text: code.substring(at, m.start)));
    final kind = styles.keys.firstWhere((k) => m.namedGroup(k) != null);
    spans.add(TextSpan(text: m[0], style: styles[kind]));
    at = m.end;
  }
  if (at < code.length) spans.add(TextSpan(text: code.substring(at)));
  return spans;
}

class CodeBlockBuilder extends MarkdownElementBuilder {
  CodeBlockBuilder({required this.colors, required this.notice});
  final ColorScheme colors;
  final void Function(String) notice;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => CodeBlock(
    code: element.textContent.trimRight(),
    language: fenceLanguage(element),
    colors: colors,
    notice: notice,
  );
}

class CodeBlock extends StatelessWidget {
  const CodeBlock({
    super.key,
    required this.code,
    required this.language,
    required this.colors,
    required this.notice,
  });
  final String code, language;
  final ColorScheme colors;
  final void Function(String) notice;

  Widget _button(IconData icon, String label, VoidCallback onTap) =>
      TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: colors.onSurfaceVariant,
          minimumSize: const Size(48, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: const TextStyle(fontSize: 13),
        ),
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(label),
      );

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: colors.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: colors.outlineVariant),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: colors.surfaceContainerHighest,
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  language.isEmpty ? 'Code' : language,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              if ('\n'.allMatches(code).length > 14)
                _button(
                  Icons.download_rounded,
                  'Save',
                  () => SharePlus.instance.share(
                    ShareParams(
                      files: [
                        XFile.fromData(
                          Uint8List.fromList(utf8.encode(code)),
                          name: 'code.${languageExtension(language)}',
                          mimeType: 'text/plain',
                        ),
                      ],
                    ),
                  ),
                ),
              _button(Icons.copy_rounded, 'Copy', () {
                Clipboard.setData(ClipboardData(text: code));
                notice('Code copied');
              }),
            ],
          ),
        ),
        // Wrapping would break indentation, so long lines scroll sideways.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(12),
          child: SelectableText.rich(
            TextSpan(
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13.5,
                height: 1.5,
                color: colors.onSurface,
              ),
              children: highlightCode(code, language, colors.brightness),
            ),
          ),
        ),
      ],
    ),
  );
}

String languageExtension(String lang) => switch (lang.toLowerCase()) {
  'python' || 'py' => 'py',
  'javascript' || 'js' => 'js',
  'typescript' || 'ts' => 'ts',
  'java' => 'java',
  'kotlin' || 'kt' => 'kt',
  'swift' => 'swift',
  'dart' => 'dart',
  'go' => 'go',
  'rust' || 'rs' => 'rs',
  'c' => 'c',
  'cpp' || 'c++' => 'cpp',
  'csharp' || 'c#' || 'cs' => 'cs',
  'ruby' || 'rb' => 'rb',
  'php' => 'php',
  'html' => 'html',
  'css' => 'css',
  'sql' => 'sql',
  'json' => 'json',
  'yaml' || 'yml' => 'yaml',
  'xml' => 'xml',
  'bash' || 'sh' || 'shell' => 'sh',
  'markdown' || 'md' => 'md',
  _ => 'txt',
};
