import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'chat_images_io.dart'
    if (dart.library.js_interop) 'chat_images_web.dart';

/// Image types every connected provider accepts. HEIC and others are refused
/// before upload with a clear reason.
String? imageMime(Uint8List b) {
  if (b.length < 12) return null;
  if (b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff) return 'image/jpeg';
  if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47) {
    return 'image/png';
  }
  if (latin1.decode(b.sublist(0, 4)) == 'RIFF' &&
      latin1.decode(b.sublist(8, 12)) == 'WEBP') {
    return 'image/webp';
  }
  if (latin1.decode(b.sublist(0, 4)) == 'GIF8') return 'image/gif';
  return null;
}

/// Content-addressed image bytes kept on this device only. Chat records hold
/// the id, so syncing a chat never uploads the picture itself.
class ChatImages {
  ChatImages(String owner) : _files = ImageFiles(owner);
  final ImageFiles _files;
  final _cache = <String, Uint8List>{};

  static String idFor(Uint8List bytes) =>
      crypto.sha256.convert(bytes).toString().substring(0, 40);

  Future<String> put(Uint8List bytes) async {
    final id = idFor(bytes);
    _cache[id] = bytes;
    await _files.write(id, bytes);
    return id;
  }

  /// Null when the image was attached on another device or removed.
  Future<Uint8List?> get(String id) async {
    if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(id)) return null;
    final hit = _cache[id];
    if (hit != null) return hit;
    try {
      final bytes = await _files.read(id);
      if (bytes != null && _cache.length < 48) _cache[id] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String id) async {
    _cache.remove(id);
    if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(id)) return;
    try {
      await _files.delete(id);
    } catch (_) {
      // Already gone.
    }
  }
}
