import 'dart:io';
import 'dart:typed_data';

import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

class GgufFiles {
  GgufFiles(this.owner);
  final String owner;

  Future<Directory> _folder() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/gguf/$owner').create(recursive: true);
  }

  Future<File> _file(String name) async =>
      File('${(await _folder()).path}/$name');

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
