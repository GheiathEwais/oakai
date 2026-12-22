import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

class ImageFiles {
  ImageFiles(this.owner);
  final String owner;

  Future<File> _file(String id) async {
    final support = await getApplicationSupportDirectory();
    final dir = await Directory(
      '${support.path}/images/$owner',
    ).create(recursive: true);
    return File('${dir.path}/$id');
  }

  Future<void> write(String id, Uint8List bytes) async {
    final file = await _file(id);
    if (!await file.exists()) await file.writeAsBytes(bytes, flush: true);
  }

  Future<Uint8List?> read(String id) async {
    final file = await _file(id);
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> delete(String id) async {
    final file = await _file(id);
    if (await file.exists()) await file.delete();
  }
}
