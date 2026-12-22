import 'dart:convert' show utf8;
import 'dart:typed_data' show Uint8List;

import 'package:pdfrx/pdfrx.dart';

import 'connections.dart' show OakError;

/// Extracted PDF text with page markers so the model can cite page numbers.
typedef PdfText = ({String text, int pages, int kept, bool truncated});

/// Joins page texts under `[Page N]` headings, stopping before [limit] UTF-8
/// bytes. A cut is stated in the text itself so the model never assumes it
/// saw the whole document.
PdfText joinPdfPages(List<String> pages, int limit, {int? total}) {
  final count = total ?? pages.length;
  final out = StringBuffer();
  var used = 0, kept = 0;
  for (var i = 0; i < pages.length; i++) {
    final body = pages[i].replaceAll(RegExp(r'[ \t]+\n'), '\n').trim();
    if (body.isEmpty) continue;
    final part = '${out.isEmpty ? '' : '\n\n'}[Page ${i + 1}]\n$body';
    final size = utf8.encode(part).length;
    if (used + size > limit - 120) {
      // Keep a partial page when nothing fits yet, cut on a character edge.
      if (kept == 0) {
        final room = limit - 120 - used;
        if (room > 200) {
          final cut = utf8.decode(
            utf8.encode(part).sublist(0, room),
            allowMalformed: true,
          );
          out.write(cut.replaceAll('\uFFFD', ''));
          kept = i + 1;
        }
      }
      out.write(_cut(count));
      return (text: '$out', pages: count, kept: kept, truncated: true);
    }
    out.write(part);
    used += size;
    kept = i + 1;
  }
  if (pages.length < count) {
    out.write(_cut(count));
    return (text: '$out', pages: count, kept: kept, truncated: true);
  }
  return (text: '$out', pages: count, kept: kept, truncated: false);
}

String _cut(int pages) =>
    '\n\n[Text cut here: the rest of this $pages-page PDF was not included '
    'because it is too long.]';

bool _ready = false;

/// Reads selectable text from a PDF. Scanned pages have no text layer, and
/// encrypted files need a password Oakai does not ask for.
Future<PdfText> readPdfText(Uint8List bytes, {required int limit}) async {
  if (!_ready) {
    await pdfrxFlutterInitialize();
    _ready = true;
  }
  final PdfDocument doc;
  try {
    doc = await PdfDocument.openData(bytes, sourceName: 'attachment.pdf');
  } on PdfPasswordException {
    throw const OakError(
      'This PDF is password protected. Save a copy without a password and try again.',
    );
  } catch (_) {
    throw const OakError(
      'This PDF could not be opened. Check the file and try again.',
    );
  }
  try {
    final pages = <String>[];
    var used = 0;
    for (final page in doc.pages) {
      final text = await page.loadSearchText(ensureLoaded: true) ?? '';
      pages.add(text);
      used += text.length;
      // Stop reading long documents once the budget is clearly spent, but
      // still report the real page count.
      if (used > limit * 2) break;
    }
    final result = joinPdfPages(pages, limit, total: doc.pages.length);
    if (result.kept == 0) {
      throw const OakError(
        'This PDF has no selectable text, which usually means it is scanned. Attach the pages as photos instead.',
      );
    }
    return result;
  } finally {
    await doc.dispose();
  }
}
