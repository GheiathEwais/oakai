import 'dart:typed_data' show BytesBuilder;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'connections.dart' show OakError;

/// Only one Android document is selected at a time. A stream requests the next
/// chunk after its consumer accepts the previous one, including during hashing.
class Document {
  Document(this.name, this.size, this._file);

  static const _channel = MethodChannel('app.oakai.android/document');
  final String name;
  final int size;
  final XFile? _file;

  static Future<List<Document>> references(XTypeGroup type) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final doc = await choose(type: type);
      return [?doc];
    }
    final files = await openFiles(acceptedTypeGroups: [type]);
    return [
      for (final file in files) Document(file.name, await file.length(), file),
    ];
  }

  static Future<Document?> choose({required XTypeGroup type}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      final file = await openFile(acceptedTypeGroups: [type]);
      return file == null
          ? null
          : Document(file.name, await file.length(), file);
    }
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('choose');
      if (info == null) return null;
      final size = info['size'];
      if (size is! int || size <= 0 || info['name'] is! String) {
        throw const OakError('Choose a downloaded file with a known size.');
      }
      return Document(info['name'], size, null);
    } on PlatformException {
      throw const OakError(
        'Cannot open this file. Save a copy on the device and retry.',
      );
    }
  }

  Stream<List<int>> openRead() async* {
    if (_file != null) {
      yield* _file.openRead();
      return;
    }
    try {
      while (true) {
        final part = await _channel.invokeMethod<Uint8List>('read');
        if (part == null) break;
        yield part;
      }
    } on PlatformException {
      throw const OakError(
        'The file could not be read. Check access and retry.',
      );
    } finally {
      await _channel.invokeMethod<void>('close');
    }
  }

  Future<Uint8List> readTextFile(int limit) =>
      readBytes(limit, 'Keep the total file size under 24 KB.');

  /// Reads the whole file, failing with [tooLarge] past [limit] bytes.
  Future<Uint8List> readBytes(int limit, String tooLarge) async {
    final bytes = BytesBuilder(copy: false);
    await for (final part in openRead()) {
      if (bytes.length + part.length > limit) {
        throw FormatException(tooLarge);
      }
      bytes.add(part);
    }
    return bytes.takeBytes();
  }
}
