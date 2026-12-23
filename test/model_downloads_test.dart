import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oakai/gguf.dart';
import 'package:oakai/gguf_io.dart';
import 'package:oakai/model_downloads.dart';
import 'package:oakai/model_library.dart';

class _Log extends DownloadLog {
  _Log([this.value]) : super('');
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
}

/// Stands in for Android's service, which writes to the external folder.
class _System extends SystemDownloads {
  _System(this.folder) : super('');
  final Directory folder;
  final rows = <String, Map<String, dynamic>>{};
  final queued = <String>[], cancelled = <String>[];
  File file(String id) => File('${folder.path}/$id.gguf');

  @override
  Future<Map<String, dynamic>> info() async => {
    'memory': 8 << 30,
    'free': 64 << 30,
  };
  @override
  Future<void> enqueue(ModelDownload job) async {
    queued.add(job.id);
    rows[job.id] = {'state': 'pending'};
  }

  @override
  Future<Map<String, Map<String, dynamic>>> status(List<String> ids) async => {
    for (final id in ids) id: rows[id] ?? {'state': 'missing'},
  };
  @override
  Future<Map<String, dynamic>> finish(String id) async {
    final bytes = await file(id).readAsBytes();
    return {
      'size': bytes.length,
      'header': Uint8List.sublistView(bytes, 0, 24),
      'sha256': sha256.convert(bytes).toString(),
    };
  }

  @override
  Future<void> cancel(String id) async {
    cancelled.add(id);
    if (await file(id).exists()) await file(id).delete();
  }
}

Uint8List _gguf() {
  final data = ByteData(4096)
    ..setUint32(0, 0x46554747, Endian.little)
    ..setUint32(4, 3, Endian.little)
    ..setUint32(8, 1, Endian.little)
    ..setUint32(16, 1, Endian.little);
  return data.buffer.asUint8List();
}

void main() {
  const id = '0123456789abcdef0123456789abcdef';
  late Directory temp, external;
  late _System system;
  late GgufStore store;
  final bytes = _gguf();

  Map<String, dynamic> record({String? hash}) => {
    'id': id,
    'name': 'tiny-Q4_K_M.gguf',
    'size': bytes.length,
    'repo': 'a/b',
    'revision': 'c' * 40,
    'path': 'tiny-Q4_K_M.gguf',
    'sha256': hash ?? sha256.convert(bytes).toString(),
  };

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('oakai-models');
    final owner = GgufStore.folderFor('user');
    external = await Directory('${temp.path}/ext/gguf/$owner').create(
      recursive: true,
    );
    system = _System(external);
    store = GgufStore(
      'user',
      files: GgufFiles(
        owner,
        internal: temp,
        external: Directory('${temp.path}/ext'),
      ),
    );
  });
  tearDown(() => temp.delete(recursive: true));

  Future<ModelDownloads> open(_Log log) async {
    final manager = ModelDownloads(
      'user',
      store,
      onInstalled: () async {},
      system: system,
      log: log,
    );
    addTearDown(manager.dispose);
    await manager.start();
    return manager;
  }

  Future<void> settle(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  test('a relaunch reattaches to a running download', () async {
    system.rows[id] = {'state': 'running', 'bytes': 1024};
    final manager = await open(_Log(jsonEncode([record()])));
    expect(manager.jobs.single.state, DownloadState.running);
    expect(manager.jobs.single.progress, .25);
    expect(system.queued, isEmpty);
  });

  test('a download finished while closed is verified and published', () async {
    await system.file(id).writeAsBytes(bytes);
    system.rows[id] = {'state': 'done'};
    final log = _Log(jsonEncode([record()]));
    final manager = await open(log);
    await settle(() => manager.jobs.isEmpty);
    expect(manager.lastInstalled, 'tiny-Q4_K_M.gguf');
    expect((await store.list()).single['id'], id);
    await settle(() => log.value == '[]');
    await store.remove(id);
    expect(await system.file(id).exists(), isFalse);
  });

  test('altered or truncated bytes are deleted, never published', () async {
    for (final (bad, message) in [
      (Uint8List.fromList(bytes)..last = 1, 'checksum'),
      (Uint8List.sublistView(bytes, 0, 2000), 'complete GGUF'),
      (Uint8List(4096), 'complete GGUF'),
    ]) {
      await system.file(id).writeAsBytes(bad);
      system.rows[id] = {'state': 'done'};
      final log = _Log(jsonEncode([record()]));
      final manager = await open(log);
      await settle(() => !manager.jobs.single.active);
      expect(manager.jobs.single.note, contains(message));
      expect(await system.file(id).exists(), isFalse);
      expect(await store.list(), isEmpty);
      await settle(() => log.value!.contains('failed'));
      expect((await open(log)).jobs.single.active, isFalse);
    }
  });

  test('retry starts over and cancel removes the job and its data', () async {
    system.rows[id] = {'state': 'failed', 'reason': 1006};
    final log = _Log(jsonEncode([record()]));
    final manager = await open(log);
    final job = manager.jobs.single;
    expect(job.note, contains('free space'));
    await manager.retry(job);
    expect(system.queued, [id]);
    expect(job.state, DownloadState.waiting);
    await system.file(id).writeAsBytes(bytes);
    await manager.cancel(job);
    expect(system.cancelled, [id]);
    expect(await system.file(id).exists(), isFalse);
    expect(log.value, '[]');
  });

  test('leftovers are swept but live downloads and models stay', () async {
    final other = 'f' * 32;
    final stale = File('${external.path}/$other.part')..writeAsStringSync('x');
    final live = File('${external.path}/$id.part')..writeAsStringSync('x');
    system.rows[id] = {'state': 'running', 'bytes': 1};
    await open(_Log(jsonEncode([record()])));
    expect(stale.existsSync(), isFalse);
    expect(live.existsSync(), isTrue);
  });

  test('untrusted saved records are dropped', () {
    expect(ModelDownload.restore(record()), isNotNull);
    expect(ModelDownload.restore({...record(), 'id': '../x'}), isNull);
    expect(ModelDownload.restore(record(hash: 'abc')), isNull);
    expect(ModelDownload.restore('x'), isNull);
  });

  test('the service is addressed by account folder, not UID', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('app.oakai.android/models');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final owner = GgufStore.folderFor('user');
    await SystemDownloads(owner).enqueue(ModelDownload.restore(record())!);
    final sent = calls.single.arguments as Map;
    expect(sent['owner'], owner);
    expect(
      sent['url'],
      'https://huggingface.co/a/b/resolve/${'c' * 40}/tiny-Q4_K_M.gguf',
    );
  });

  test('installable files sort by size and skip split and vision parts', () {
    Map<String, dynamic> file(String name, int size) => {
      'rfilename': name,
      'size': size,
      'lfs': {'sha256': 'a' * 64},
    };
    final files = installableFiles([
      file('m-Q8_0.gguf', 3 << 30),
      file('m-Q2_K.gguf', 1 << 30),
      file('mmproj-F16.gguf', 100),
      file('m-00001-of-00002.gguf', 100),
      {'rfilename': 'README.md', 'size': 50},
    ]);
    expect(files.map((f) => f['rfilename']), ['m-Q2_K.gguf', 'm-Q8_0.gguf']);
    expect(sizeRange(files), '2 files · 1.00 GiB – 3.00 GiB');
  });

  test('labels quantizations and counts', () {
    expect(quantLabel('qwen2.5-0.5b-instruct-q4_k_m.gguf'), 'Q4_K_M');
    expect(quantLabel('Model-UD-IQ2_XXS.gguf'), 'UD-IQ2_XXS');
    expect(quantLabel('x-fp16.gguf'), 'FP16');
    expect(quantLabel('plain.gguf'), isNull);
    expect(compactCount(42293579), '42.3M');
    expect(compactCount(999999), '1M');
    expect(compactCount(1500), '1.5K');
    expect(compactCount(12), '12');
    expect(mayNotFit(8 << 30, 8 << 30), isTrue);
    expect(mayNotFit(8 << 30, null), isFalse);
  });

  testWidgets('download rows fit 320 px at 200% text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final job = ModelDownload.restore({
      ...record(),
      'failed': 'Download interrupted. Check your connection and retry.',
    })!;
    for (final brightness in Brightness.values) {
      for (final state in DownloadState.values) {
        job.state = state;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: DownloadTile(job: job, onCancel: () {}, onRetry: () {}),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(
          find.text('Retry'),
          state == DownloadState.failed ? findsOneWidget : findsNothing,
        );
      }
    }
  });
}
