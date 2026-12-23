import 'dart:js_interop';
import 'dart:typed_data';

import 'package:llamadart/llamadart.dart';
import 'package:web/web.dart' as web;

// package:web lacks the async iterable methods on FileSystemDirectoryHandle.
extension type _Directory(JSObject _) implements JSObject {
  external _Keys keys();
}

extension type _Keys(JSObject _) implements JSObject {
  external JSPromise<_Entry> next();
}

extension type _Entry(JSObject _) implements JSObject {
  external bool get done;
  external String get value;
}

class GgufFiles {
  GgufFiles(this.owner);
  final String owner;

  Future<web.FileSystemDirectoryHandle> _folder() async {
    final root = await web.window.navigator.storage.getDirectory().toDart;
    return root
        .getDirectoryHandle(
          'oakai-gguf-$owner',
          web.FileSystemGetDirectoryOptions(create: true),
        )
        .toDart;
  }

  Future<web.FileSystemFileHandle> _file(
    String name, {
    bool create = false,
  }) async => (await _folder())
      .getFileHandle(name, web.FileSystemGetFileOptions(create: create))
      .toDart;

  /// Another tab may still be installing, so leave partial files alone.
  Future<void> sweep(Set<String> keep) async {}

  Stream<String> names() async* {
    final keys = _Directory(await _folder()).keys();
    while (true) {
      final entry = await keys.next().toDart;
      if (entry.done) return;
      yield entry.value;
    }
  }

  Future<void> write(String name, Stream<Uint8List> bytes) async {
    final file = await _file(name, create: true);
    final output = await file.createWritable().toDart;
    try {
      await for (final chunk in bytes) {
        await output.write(chunk.toJS).toDart;
      }
      await output.close().toDart;
    } catch (_) {
      try {
        await output.abort().toDart;
      } catch (_) {
        // A failed write may already have closed the stream.
      }
      rethrow;
    }
  }

  Future<int> size(String name) async =>
      (await (await _file(name)).getFile().toDart).size;

  Future<String> metadata(String name) async {
    final file = await (await _file(name)).getFile().toDart;
    if (file.size > 4096) throw const FormatException();
    return (await file.text().toDart).toDart;
  }

  Future<void> delete(String name) async {
    await (await _folder()).removeEntry(name).toDart;
  }

  Future<ModelSource> source(String name) async =>
      WebModelSource.file(await _file(name));
}
