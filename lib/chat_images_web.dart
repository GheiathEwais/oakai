import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Browser origin-private storage, the same store the GGUF models use.
class ImageFiles {
  ImageFiles(this.owner);
  final String owner;

  Future<web.FileSystemDirectoryHandle> _folder() async {
    final root = await web.window.navigator.storage.getDirectory().toDart;
    return root
        .getDirectoryHandle(
          'oakai-images-$owner',
          web.FileSystemGetDirectoryOptions(create: true),
        )
        .toDart;
  }

  Future<void> write(String id, Uint8List bytes) async {
    final file = await (await _folder())
        .getFileHandle(id, web.FileSystemGetFileOptions(create: true))
        .toDart;
    final output = await file.createWritable().toDart;
    try {
      await output.write(bytes.toJS).toDart;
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

  Future<Uint8List?> read(String id) async {
    try {
      final handle = await (await _folder()).getFileHandle(id).toDart;
      final file = await handle.getFile().toDart;
      return (await file.arrayBuffer().toDart).toDart.asUint8List();
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String id) async {
    await (await _folder()).removeEntry(id).toDart;
  }
}
