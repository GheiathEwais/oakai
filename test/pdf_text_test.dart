import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/pdf_text.dart';

void main() {
  test('marks pages and skips empty ones', () {
    final r = joinPdfPages(['First  \nline', '   ', 'Third'], 10000);
    expect(r.text, '[Page 1]\nFirst\nline\n\n[Page 3]\nThird');
    expect((r.pages, r.kept, r.truncated), (3, 3, false));
  });

  test('cuts long documents and says so within the limit', () {
    final pages = List.generate(40, (i) => 'Page body $i ' * 60);
    final r = joinPdfPages(pages, 8000);
    expect(r.truncated, isTrue);
    expect(r.kept, lessThan(40));
    expect(r.text, contains('[Page ${r.kept}]'));
    expect(r.text, endsWith('because it is too long.]'));
    expect(utf8.encode(r.text).length, lessThanOrEqualTo(8000));
  });

  test('keeps part of one huge first page on a character boundary', () {
    final r = joinPdfPages(['é' * 20000], 4000);
    expect((r.kept, r.truncated), (1, true));
    expect(r.text, isNot(contains('\uFFFD')));
    expect(utf8.encode(r.text).length, lessThanOrEqualTo(4000));
  });

  test('reports unread pages as cut', () {
    final r = joinPdfPages(['a'], 4000, total: 9);
    expect((r.pages, r.kept, r.truncated), (9, 1, true));
    expect(r.text, contains('9-page PDF'));
  });

  test('a document with no text keeps nothing', () {
    expect(joinPdfPages(['', ' \n '], 4000).kept, 0);
  });
}
