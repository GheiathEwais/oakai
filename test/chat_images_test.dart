import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/chat_images.dart';

Uint8List bytes(List<int> head) =>
    Uint8List.fromList([...head, ...List.filled(16, 0)]);

void main() {
  test('accepts the formats every provider reads, by content not name', () {
    expect(imageMime(bytes([0xff, 0xd8, 0xff, 0xe0])), 'image/jpeg');
    expect(imageMime(bytes([0x89, 0x50, 0x4e, 0x47])), 'image/png');
    expect(
      imageMime(bytes([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits])),
      'image/webp',
    );
    expect(imageMime(bytes('GIF89a'.codeUnits)), 'image/gif');
  });

  test('refuses HEIC, truncated and unknown data', () {
    // ISO-BMFF "ftypheic", as many phone cameras save by default.
    expect(imageMime(bytes([0, 0, 0, 24, ...'ftypheic'.codeUnits])), isNull);
    expect(imageMime(Uint8List.fromList([0xff, 0xd8])), isNull);
    expect(imageMime(bytes('hello world!'.codeUnits)), isNull);
  });

  test('ids are stable, content-addressed and path-safe', () {
    final a = bytes([1, 2, 3]);
    expect(ChatImages.idFor(a), ChatImages.idFor(Uint8List.fromList(a)));
    expect(ChatImages.idFor(a), matches(RegExp(r'^[a-f0-9]{40}$')));
    expect(ChatImages.idFor(a), isNot(ChatImages.idFor(bytes([1, 2, 4]))));
  });
}
