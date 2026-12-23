import 'dart:io';
import 'dart:typed_data';

import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

class GgufFiles {
  GgufFiles(this.owner, {this.internal, this.external});
  final String owner;

  /// Test overrides for the platform folders.
  final Directory? internal, external;

  Future<Directory> _folder() async {
    final support = internal ?? await getApplicationSupportDirectory();
    return Directory('${support.path}/gguf/$owner').create(recursive: true);
  }

  /// Where Android's download service leaves models. See ModelDownloads.kt.
  Future<Directory?> _downloads() async {
    final root =
        external ??
        (Platform.isAndroid ? await getExternalStorageDirectory() : null);
    return root == null ? null : Directory('${root.path}/gguf/$owner');
  }

  Future<File> _file(String name) async {
    final file = File('${(await _folder()).path}/$name');
    if (!name.endsWith('.gguf') || await file.exists()) return file;
    final folder = await _downloads();
    if (folder == null) return file;
    final downloaded = File('${folder.path}/$name');
    return await downloaded.exists() ? downloaded : file;
  }

  /// Deletes model data left behind when an install was killed midway.
  Future<void> sweep(Set<String> keep) async {
    final pattern = RegExp(r'^([0-9a-f]{32})(-[0-9]+)?\.(gguf|part)$');
    final folder = await _folder();
    for (final place in [folder, await _downloads()]) {
      if (place == null || !await place.exists()) continue;
      await for (final file in place.list(followLinks: false)) {
        final id = pattern.firstMatch(file.uri.pathSegments.last)?.group(1);
        if (file is! File || id == null || keep.contains(id)) continue;
        if (await File('${folder.path}/$id.json').exists()) continue;
        await file.delete();
      }
    }
  }

  Stream<String> names() async* {
    await for (final file in (await _folder()).list(followLinks: false)) {
      if (file is File) yield file.uri.pathSegments.last;
    }
  }

  Future<void> write(String name, Stream<Uint8List> bytes) async {
    final output = await (await _file(name)).open(mode: FileMode.write);
    try {
      await for (final chunk in bytes) {
        await output.writeFrom(chunk);
      }
      await output.flush();
    } finally {
      await output.close();
    }
  }

  Future<int> size(String name) async => (await _file(name)).length();

  Future<String> metadata(String name) async {
    final file = await _file(name);
    if (await file.length() > 4096) throw const FormatException();
    return file.readAsString();
  }

  Future<void> delete(String name) async {
    final file = await _file(name);
    if (await file.exists()) await file.delete();
  }

  Future<ModelSource> source(String name) async =>
      ModelSource.path((await _file(name)).path);
}
