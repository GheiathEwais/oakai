import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:llamadart/llamadart.dart';

import 'connections.dart' show OakError;
import 'gguf_io.dart' if (dart.library.js_interop) 'gguf_web.dart';

const _invalidFile = OakError('Choose a complete GGUF v2 or v3 model file.');
const _unavailable = OakError(
  'This model is missing or incomplete. Install it again.',
);
const _busy = OakError('Wait for the current model operation to finish.');
final _idPattern = RegExp(r'^[0-9a-f]{32}$');
final _hashPattern = RegExp(r'^[0-9a-f]{64}$');

// GGUF stores two little-endian uint64 counts after the magic and version.
// Read the halves separately because dart2js cannot represent arbitrary uint64s.
void _checkHeader(Uint8List bytes, int size) {
  final data = ByteData.sublistView(bytes);
  int word(int offset) => data.getUint32(offset, Endian.little);
  final tensors = word(8);
  final metadata = word(16);
  if (word(0) != 0x46554747 ||
      !const [2, 3].contains(word(4)) ||
      word(12) != 0 ||
      word(20) != 0 ||
      tensors == 0 ||
      metadata == 0 ||
      24 + tensors * 24 + metadata * 12 >= size) {
    throw _invalidFile;
  }
}

class GgufStore {
  GgufStore(String uid, {GgufFiles? files})
    : _owner = uid,
      _files = files ?? GgufFiles(folderFor(uid));

  /// The account's folder name. The UID itself never becomes a path.
  static String folderFor(String uid) =>
      crypto.sha256.convert(utf8.encode(uid)).toString();

  static String newId() {
    final random = Random.secure();
    return hex.encode(List.generate(16, (_) => random.nextInt(256)));
  }

  final String _owner;
  final GgufFiles _files;
  LlamaEngine? _engine;
  String? _loadedId;
  bool _busyNow = false;
  bool _disposed = false;
  int _generation = 0;

  void _begin() {
    if (_disposed) throw const OakError('Sign in again to use local models.');
    if (_busyNow) throw _busy;
    _busyNow = true;
  }

  Future<Map<String, dynamic>> _read(String id) async {
    if (!_idPattern.hasMatch(id)) throw _unavailable;
    final data = jsonDecode(await _files.metadata('$id.json'));
    if (data is! Map ||
        data['name'] is! String ||
        data['size'] is! int ||
        data['sha256'] is! String ||
        !_hashPattern.hasMatch(data['sha256']) ||
        data['size'] != await _files.size('$id.gguf')) {
      throw _unavailable;
    }
    // Device filenames stay random. The same account can reconnect an agent
    // or a synced chat only when it has the exact same model bytes.
    final key = _modelKey(data['sha256']);
    return {'id': id, 'key': key, 'name': data['name'], 'size': data['size']};
  }

  String _modelKey(String digest) =>
      crypto.sha256.convert(utf8.encode('$_owner/$digest')).toString();

  Future<List<Map<String, dynamic>>> list() async {
    final models = <Map<String, dynamic>>[];
    try {
      await for (final file in _files.names()) {
        if (!file.endsWith('.json')) continue;
        try {
          models.add(await _read(file.substring(0, file.length - 5)));
        } catch (_) {
          // A partial install or a removal in another tab must not hide other models.
        }
      }
    } catch (_) {
      throw const OakError(
        'Allow local storage to open models on this device.',
      );
    }
    models.sort((a, b) => (a['name'] as String).compareTo(b['name']));
    return models;
  }

  Future<bool> hasDigest(String sha256) async =>
      (await list()).any((m) => m['key'] == _modelKey(sha256));

  Future<void> sweep(Set<String> keep) => _files.sweep(keep);

  /// Publishes a file the system downloaded, once its contents match what
  /// Hugging Face listed. Deletes it otherwise.
  Future<void> adopt({
    required String id,
    required String name,
    required int size,
    required String sha256,
    required int actualSize,
    required String actualSha256,
    required Uint8List header,
  }) async {
    if (!_idPattern.hasMatch(id)) throw _unavailable;
    try {
      if (actualSize != size ||
          size <= 24 ||
          header.length != 24 ||
          await _files.size('$id.gguf') != size) {
        throw _invalidFile;
      }
      _checkHeader(header, size);
      if (actualSha256 != sha256) {
        throw const OakError(
          'The SHA-256 checksum does not match. Download the file again.',
        );
      }
      if (await hasDigest(sha256)) {
        throw const OakError('This model is already installed.');
      }
      await _files.write(
        '$id.json',
        Stream.value(
          utf8.encode(
            jsonEncode({'name': name, 'size': size, 'sha256': sha256}),
          ),
        ),
      );
    } catch (_) {
      for (final file in ['$id.json', '$id.gguf']) {
        try {
          await _files.delete(file);
        } catch (_) {
          // The file may never have been created.
        }
      }
      rethrow;
    }
  }

  Future<void> install({
    required String name,
    required int size,
    required Stream<List<int>> bytes,
    String? sha256,
    required void Function(double) progress,
  }) async {
    final label = name.trim();
    final expected = sha256?.trim().toLowerCase();
    if (label.isEmpty || label.length > 255 || size <= 24) throw _invalidFile;
    if (expected != null &&
        expected.isNotEmpty &&
        !_hashPattern.hasMatch(expected)) {
      throw const OakError('Enter a 64-character SHA-256 checksum.');
    }
    final id = newId();
    final digest = AccumulatorSink<crypto.Digest>();
    final hash = crypto.sha256.startChunkedConversion(digest);
    final header = Uint8List(24);
    var received = 0;
    var reported = 0;

    Stream<Uint8List> checkedBytes() async* {
      await for (final input in bytes) {
        if (_disposed) throw const OakError('Installation cancelled.');
        if (input.length > size - received) throw _invalidFile;
        for (int start = 0; start < input.length; start += 256 * 1024) {
          final end = min(start + 256 * 1024, input.length);
          final chunk = input is Uint8List
              ? Uint8List.sublistView(input, start, end)
              : Uint8List.fromList(input.sublist(start, end));
          if (received < header.length) {
            final limit = min(received + chunk.length, header.length);
            header.setRange(received, limit, chunk);
            if (limit == header.length) _checkHeader(header, size);
          }
          received += chunk.length;
          hash.add(chunk);
          yield chunk;
          final percent = received * 100 ~/ size;
          if (percent > reported && percent < 100) {
            reported = percent;
            progress(percent / 100);
          }
          if (_disposed) throw const OakError('Installation cancelled.');
        }
      }
      if (received != size) throw _invalidFile;
      hash.close();
      if (expected != null &&
          expected.isNotEmpty &&
          digest.events.single.toString() != expected) {
        throw const OakError(
          'The SHA-256 checksum does not match. Download the file again.',
        );
      }
    }

    _begin();
    var installed = false;
    try {
      final existing = await list();
      const duplicate = OakError('This model is already installed.');
      if (expected != null &&
          existing.any((m) => m['key'] == _modelKey(expected))) {
        throw duplicate;
      }
      progress(0);
      await _files.write('$id.gguf', checkedBytes());
      if (await _files.size('$id.gguf') != size) throw _invalidFile;
      final digestText = digest.events.single.toString();
      if (existing.any((m) => m['key'] == _modelKey(digestText))) {
        throw duplicate;
      }
      // A separate, tiny metadata file publishes the already verified model.
      // Neither the user-supplied name nor the UID ever becomes a path.
      final metadata = jsonEncode({
        'name': label,
        'size': size,
        'sha256': digestText,
      });
      await _files.write('$id.json', Stream.value(utf8.encode(metadata)));
      installed = true;
      progress(1);
    } on OakError {
      rethrow;
    } catch (_) {
      throw const OakError(
        'Couldn’t save the model. Check the download and free space on this device.',
      );
    } finally {
      if (!installed) {
        for (final file in ['$id.json', '$id.gguf']) {
          try {
            await _files.delete(file);
          } catch (_) {
            // The file may never have been created.
          }
        }
      }
      _busyNow = false;
    }
  }

  String? get loadedId => _loadedId;
  Future<void> unload() async {
    _begin();
    try {
      await _unload();
    } finally {
      _busyNow = false;
    }
  }

  Future<void> _unload() async {
    final engine = _engine;
    _engine = null;
    _loadedId = null;
    await engine?.dispose();
  }

  Future<void> remove(String id) async {
    if (!_idPattern.hasMatch(id)) throw _unavailable;
    _begin();
    try {
      if (_loadedId == id) await _unload();
      await _files.delete('$id.gguf');
      await _files.delete('$id.json');
    } catch (_) {
      throw const OakError(
        'Couldn’t remove the model. Close any other tab using it and try again.',
      );
    } finally {
      _busyNow = false;
    }
  }

  Stream<String> generate(
    String id,
    List<Map<String, dynamic>> turns,
    String instructions,
  ) async* {
    if (!_idPattern.hasMatch(id)) throw _unavailable;
    _begin();
    final run = ++_generation;
    try {
      if (_loadedId != id) {
        await _unload();
        await _read(id);
        final source = await _files.source('$id.gguf');
        if (run != _generation) return;
        final engine = await LlamaEngine.load(
          LlamaModel(source),
          params: const ModelParams(
            device: ComputeDevice.cpu,
            gpuLayers: 0,
            numberOfThreads: 1,
            numberOfThreadsBatch: 1,
            contextSize: 2048,
          ),
        );
        if (run != _generation) {
          await engine.dispose();
          return;
        }
        _engine = engine;
        _loadedId = id;
      }
      final history = [
        if (instructions.trim().isNotEmpty)
          LlamaChatMessage.fromText(
            role: LlamaChatRole.system,
            text: instructions,
          ),
        for (final turn in turns)
          LlamaChatMessage.fromText(
            role: switch (turn['role']) {
              'user' => LlamaChatRole.user,
              'assistant' => LlamaChatRole.assistant,
              _ => throw const OakError(
                'Invalid chat history. Start a new chat.',
              ),
            },
            text: turn['text'] as String,
          ),
      ];
      final stream = _engine!.create(
        history,
        params: const GenerationParams(maxTokens: 512, temp: 0.6),
        enableThinking: false,
      );
      var hasText = false;
      await for (final chunk in stream) {
        if (run != _generation) return;
        if (chunk.text.isNotEmpty) {
          hasText = true;
          yield chunk.text;
        }
      }
      if (!hasText && run == _generation) {
        throw const OakError(
          'The local model returned no text. Try a shorter prompt.',
        );
      }
    } on OakError {
      rethrow;
    } catch (_) {
      if (run != _generation) return;
      if (_loadedId != id) {
        throw const OakError(
          'Couldn’t load the GGUF model. Check device memory and model compatibility.',
        );
      }
      throw const OakError(
        'Couldn’t generate a reply on this device. Try a shorter chat or a smaller model.',
      );
    } finally {
      _busyNow = false;
    }
  }

  void stop() {
    _generation++;
    _engine?.cancelGeneration();
  }

  Future<void> dispose() async {
    _disposed = true;
    stop();
    await _unload();
  }
}
