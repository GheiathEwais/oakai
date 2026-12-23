import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'connections.dart' show Data, OakError;
import 'gguf.dart';

enum DownloadState { waiting, running, verifying, failed }

class ModelDownload {
  ModelDownload({
    required this.id,
    required this.name,
    required this.size,
    this.repo,
    this.revision,
    this.path,
    this.sha256,
  });

  final String id, name;
  final int size;

  /// Where a Hugging Face file came from; null for an imported file.
  final String? repo, revision, path, sha256;
  DownloadState state = DownloadState.waiting;
  int received = 0;

  /// Why the job waits or failed.
  String? note;
  bool get remote => repo != null;
  bool get active => state != DownloadState.failed;
  double get progress => (received / size).clamp(0.0, 1.0);
  Uri get url =>
      Uri.https('huggingface.co', '/$repo/resolve/$revision/$path');

  Data toJson() => {
    'id': id,
    'name': name,
    'size': size,
    'repo': repo,
    'revision': revision,
    'path': path,
    'sha256': sha256,
    if (state == DownloadState.failed) 'failed': note ?? '',
  };

  /// Null for a record this version cannot trust, so it is dropped.
  static ModelDownload? restore(Object? data) {
    if (data case {
      'id': final String id,
      'name': final String name,
      'size': final int size,
      'repo': final String repo,
      'revision': final String revision,
      'path': final String path,
      'sha256': final String sha256,
    } when RegExp(r'^[0-9a-f]{32}$').hasMatch(id) &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      final job = ModelDownload(
        id: id,
        name: name,
        size: size,
        repo: repo,
        revision: revision,
        path: path,
        sha256: sha256,
      );
      if (data['failed'] case final String reason) {
        job
          ..state = DownloadState.failed
          ..note = reason;
      }
      return job;
    }
    return null;
  }
}

/// The Android download service. Each call names one account's folder.
class SystemDownloads {
  const SystemDownloads(this.owner);
  final String owner;
  static const _channel = MethodChannel('app.oakai.android/models');

  Future<Data> info() async =>
      Data.from((await _channel.invokeMapMethod<String, dynamic>('info'))!);

  Future<void> enqueue(ModelDownload job) => _channel.invokeMethod('enqueue', {
    'owner': owner,
    'id': job.id,
    'name': job.name,
    'url': job.url.toString(),
  });

  Future<Map<String, Data>> status(List<String> ids) async {
    final rows = await _channel.invokeMapMethod<String, Map<Object?, Object?>>(
      'status',
      {'owner': owner, 'ids': ids},
    );
    return {for (final row in rows!.entries) row.key: Data.from(row.value)};
  }

  Future<Data> finish(String id) async => Data.from(
    (await _channel.invokeMapMethod<String, dynamic>('finish', {
      'owner': owner,
      'id': id,
    }))!,
  );

  Future<void> cancel(String id) =>
      _channel.invokeMethod('cancel', {'owner': owner, 'id': id});
}

/// Where unfinished downloads are remembered between launches.
class DownloadLog {
  const DownloadLog(this.owner);
  final String owner;
  String get _key => 'model-downloads-$owner';
  Future<String?> read() => SharedPreferencesAsync().getString(_key);
  Future<void> write(String value) =>
      SharedPreferencesAsync().setString(_key, value);
}

/// Owns model installs for one account, independent of the page showing them.
///
/// On Android, downloads belong to the system and outlive the process; this
/// class reattaches on the next launch and verifies what arrived. Elsewhere,
/// and for imported files, the bytes stream through Oakai while it is open.
class ModelDownloads extends ChangeNotifier {
  ModelDownloads(
    String uid,
    this._store, {
    required this.onInstalled,
    SystemDownloads? system,
    DownloadLog? log,
  }) : _system =
           system ??
           (!kIsWeb && defaultTargetPlatform == TargetPlatform.android
               ? SystemDownloads(GgufStore.folderFor(uid))
               : null),
       _log = log ?? DownloadLog(GgufStore.folderFor(uid));

  final GgufStore _store;
  final SystemDownloads? _system;
  final DownloadLog _log;
  final Future<void> Function() onInstalled;
  final jobs = <ModelDownload>[];
  bool get inBackground => _system != null;

  /// Total device memory in bytes, where the platform reports it.
  int? memory;

  /// The name of the model installed most recently in this run.
  String? lastInstalled;

  Timer? _timer;
  bool _checking = false, _disposed = false;
  Future<void> _verifying = Future.value();
  http.Client? _client;
  ModelDownload? _streaming;
  final _ready = Completer<void>();

  Future<void> start() async {
    try {
      if (_system != null) {
        final saved = await _log.read();
        if (saved != null) {
          for (final item in jsonDecode(saved) as List) {
            final job = ModelDownload.restore(item);
            if (job != null) jobs.add(job);
          }
        }
      }
      await _store.sweep({for (final job in jobs) job.id});
      memory = (await _system?.info())?['memory'] as int?;
    } catch (_) {
      // Browsing and installed models still work without old downloads.
    } finally {
      _ready.complete();
    }
    _changed();
    await check();
  }

  void _changed() {
    if (_disposed) return;
    final poll =
        _system != null &&
        jobs.any(
          (job) =>
              job.remote &&
              job.active &&
              job.state != DownloadState.verifying,
        );
    if (!poll) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => check());
    }
    notifyListeners();
  }

  Future<void> _save() async {
    if (_system == null) return;
    await _log.write(
      jsonEncode([
        for (final job in jobs)
          if (job.remote) job.toJson(),
      ]),
    );
  }

  Future<void> _fail(ModelDownload job, String reason) async {
    job
      ..state = DownloadState.failed
      ..note = reason;
    _changed();
    await _save();
  }

  Future<void> download({
    required String name,
    required int size,
    required String repo,
    required String revision,
    required String path,
    required String sha256,
  }) async {
    await _ready.future;
    if (jobs.any((job) => job.sha256 == sha256)) {
      throw const OakError('This model is already in your downloads.');
    }
    if (await _store.hasDigest(sha256)) {
      throw const OakError('This model is already installed.');
    }
    await _begin(
      ModelDownload(
        id: GgufStore.newId(),
        name: name,
        size: size,
        repo: repo,
        revision: revision,
        path: path,
        sha256: sha256,
      ),
    );
  }

  Future<void> _begin(ModelDownload job) async {
    final system = _system;
    if (system == null) {
      return _stream(job, () async {
        final client = _client = http.Client();
        final res = await client
            .send(http.Request('GET', job.url))
            .timeout(const Duration(seconds: 40));
        if (res.statusCode != 200) {
          throw const OakError('This file is unavailable for public download.');
        }
        return res.stream.timeout(const Duration(seconds: 60));
      });
    }
    int? free;
    try {
      free = (await system.info())['free'] as int?;
    } on PlatformException {
      throw const OakError('Device storage is unavailable. Try again later.');
    }
    if (free != null && free < job.size + 256 * 1024 * 1024) {
      throw const OakError(
        'There isn’t enough free space on this device for that model.',
      );
    }
    // Saved first: a crash here leaves a job to retry, not a stray download.
    if (!jobs.contains(job)) jobs.add(job);
    await _save();
    try {
      await system.enqueue(job);
    } on PlatformException {
      await _fail(
        job,
        'Android’s download service didn’t start. Check that Download Manager is enabled.',
      );
      return;
    }
    _changed();
  }

  Future<void> import({
    required String name,
    required int size,
    required Stream<List<int>> Function() open,
  }) async {
    await _ready.future;
    await _stream(
      ModelDownload(id: GgufStore.newId(), name: name, size: size),
      () async => open(),
    );
  }

  Future<void> _stream(
    ModelDownload job,
    Future<Stream<List<int>>> Function() open,
  ) async {
    if (_streaming != null) {
      throw const OakError('Wait for the current model to finish.');
    }
    _streaming = job;
    if (!jobs.contains(job)) jobs.add(job);
    job.state = DownloadState.running;
    _changed();
    try {
      final bytes = await open();
      await _store.install(
        name: job.name,
        size: job.size,
        sha256: job.sha256,
        bytes: bytes.map((part) {
          if (_disposed || !jobs.contains(job)) {
            throw const OakError('Cancelled.');
          }
          return part;
        }),
        progress: (value) {
          job.received = (value * job.size).round();
          _changed();
        },
      );
      await _installed(job);
    } catch (e) {
      if (!_disposed && jobs.contains(job)) {
        await _fail(
          job,
          e is OakError
              ? e.message
              : 'Download interrupted. Check your connection and retry.',
        );
      }
    } finally {
      _client?.close();
      _client = null;
      _streaming = null;
    }
  }

  Future<void> _installed(ModelDownload job) async {
    jobs.remove(job);
    lastInstalled = job.name;
    await _save();
    if (_disposed) return;
    await onInstalled();
    _changed();
  }

  /// Reads the system's progress and picks up downloads that have finished.
  Future<void> check() async {
    final system = _system;
    if (system == null || _checking || _disposed) return;
    final waiting = [
      for (final job in jobs)
        if (job.remote && job.active && job.state != DownloadState.verifying)
          job,
    ];
    if (waiting.isEmpty) return;
    _checking = true;
    try {
      final rows = await system.status([for (final job in waiting) job.id]);
      for (final job in waiting) {
        final row = rows[job.id];
        if (row == null || !jobs.contains(job) || !job.active) continue;
        final bytes = row['bytes'] as int?;
        if (bytes != null && bytes >= 0) job.received = bytes;
        final reason = row['reason'] as int?;
        switch (row['state']) {
          case 'done':
            job
              ..state = DownloadState.verifying
              ..received = job.size
              ..note = null;
            _verifying = _verifying.then((_) => _verify(system, job));
          case 'failed':
            await _fail(job, _failure(reason));
          case 'missing':
            await _fail(job, 'The download was stopped.');
          case 'running':
            job
              ..state = DownloadState.running
              ..note = null;
          default:
            job
              ..state = DownloadState.waiting
              // DownloadManager.PAUSED_* codes.
              ..note = switch (reason) {
                2 => 'Waiting for a network connection',
                3 => 'Waiting for Wi-Fi',
                1 => 'Connection lost. Retrying soon',
                _ => null,
              };
        }
      }
    } on PlatformException {
      // The service can restart; the next check reads it again.
    } finally {
      _checking = false;
    }
    _changed();
  }

  Future<void> _verify(SystemDownloads system, ModelDownload job) async {
    if (_disposed || !jobs.contains(job)) return;
    try {
      final found = await system.finish(job.id);
      // After sign-out the file waits for this account's next launch.
      if (_disposed) return;
      if (!jobs.contains(job)) return await system.cancel(job.id);
      await _store.adopt(
        id: job.id,
        name: job.name,
        size: job.size,
        sha256: job.sha256!,
        actualSize: found['size'] as int,
        actualSha256: found['sha256'] as String,
        header: found['header'] as Uint8List,
      );
      if (!jobs.contains(job)) return;
      await _installed(job);
    } catch (e) {
      if (_disposed || !jobs.contains(job)) return;
      await _fail(
        job,
        e is OakError
            ? e.message
            : 'Couldn’t check the downloaded file. Download it again.',
      );
    }
  }

  // HTTP status codes and DownloadManager.ERROR_* share this field.
  static String _failure(int? reason) => switch (reason) {
    1006 => 'There isn’t enough free space on this device.',
    1007 => 'Device storage is unavailable.',
    401 || 403 || 404 => 'This file is unavailable for public download.',
    429 => 'Hugging Face is limiting downloads. Try again later.',
    _ => 'Download interrupted. Check your connection and retry.',
  };

  Future<void> cancel(ModelDownload job) async {
    jobs.remove(job);
    if (_streaming == job) _client?.close();
    _changed();
    await _save();
    if (job.remote) await _system?.cancel(job.id);
  }

  /// Starts a failed Hugging Face download again from the beginning.
  Future<void> retry(ModelDownload job) async {
    if (job.active || !job.remote) return;
    job
      ..state = DownloadState.waiting
      ..received = 0
      ..note = null;
    try {
      await _begin(job);
    } on OakError catch (e) {
      await _fail(job, e.message);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _client?.close();
    super.dispose();
  }
}
