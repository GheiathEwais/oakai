import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'session.dart';

String modelBytes(num size) => size >= 1e9
    ? '${(size / 1e9).toStringAsFixed(size >= 1e11 ? 0 : 1)} GB'
    : '${(size / 1e6).toStringAsFixed(0)} MB';

String _count(num n) => n >= 1e6
    ? '${(n / 1e6).toStringAsFixed(1)}M'
    : n >= 1e3
    ? '${(n / 1e3).toStringAsFixed(1)}K'
    : '$n';

String _params(num n) =>
    n >= 1e9 ? '${(n / 1e9).round()}B' : '${(n / 1e6).round()}M';

/// LM Studio's native REST API (0.4.0 and later).
class LmStudioClient {
  LmStudioClient(this.connection, {http.Client? client})
    : _http = client ?? http.Client();

  final Data connection;
  final http.Client _http;

  void close() => _http.close();

  Future<Data> _call(
    String method,
    List<String> path, {
    Data? body,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final request =
        http.Request(
            method,
            Gateway.lmOrigin(connection['baseUrl'] as String)
                .replace(pathSegments: ['api', 'v1', 'models', ...path]),
          )
          ..followRedirects = false;
    final token = connection['token'];
    if (token is String && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(timeout),
      ).timeout(timeout);
    } on TimeoutException {
      throw const OakError('LM Studio took too long to respond. Try again.');
    } on http.ClientException {
      throw const OakError(
        'Cannot reach LM Studio. Join the same network and check that its server is running.',
      );
    }
    Object? data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      data = null;
    }
    if (response.statusCode < 200 || response.statusCode > 299) {
      throw LmStudioError(response.statusCode, _reason(data));
    }
    if (data is! Data) {
      throw const OakError(
        'Unexpected reply from LM Studio. Update LM Studio to 0.4.0 or later.',
      );
    }
    return data;
  }

  static String? _reason(Object? data) {
    if (data is! Map) return null;
    final error = data['error'];
    final text = error is Map ? error['message'] : error ?? data['message'];
    return text is String && text.trim().isNotEmpty ? text.trim() : null;
  }

  Future<List<Data>> models() async {
    final data = await _call('GET', const []);
    if (data['models'] is! List) {
      throw const OakError(
        'Unexpected reply from LM Studio. Update LM Studio to 0.4.0 or later.',
      );
    }
    return List<Data>.from(data['models']);
  }

  /// Large models can take minutes to read from disk.
  Future<Data> load(String model, [Data options = const {}]) => _call(
    'POST',
    const ['load'],
    body: {'model': model, ...options},
    timeout: const Duration(minutes: 15),
  );

  Future<Data> unload(String instanceId) => _call(
    'POST',
    const ['unload'],
    body: {'instance_id': instanceId},
    timeout: const Duration(minutes: 1),
  );

  Future<Data> download(String model, {String? quantization}) => _call(
    'POST',
    const ['download'],
    body: {'model': model, 'quantization': ?quantization},
    timeout: const Duration(minutes: 1),
  );

  Future<Data> downloadStatus(String jobId) =>
      _call('GET', ['download', 'status', jobId]);
}

class LmStudioError extends OakError {
  LmStudioError(this.status, String? reason)
    : super(
        reason != null
            ? 'LM Studio: $reason'
            : status == 401 || status == 403
            ? 'LM Studio rejected the token. Check the API token and its model permissions.'
            : status == 404
            ? 'LM Studio doesn’t support this action. Update it to 0.4.0 or later.'
            : 'LM Studio returned HTTP $status. Check the server log.',
      );
  final int status;
}

class LmDownload {
  LmDownload({
    required this.jobId,
    required this.name,
    this.status = 'downloading',
    this.total,
  });

  factory LmDownload.fromJson(Data data) => LmDownload(
    jobId: data['job_id'] as String,
    name: data['name'] as String,
    total: data['total'] as num?,
  );

  final String jobId;
  final String name;
  String status;
  num? total;
  num downloaded = 0;
  num? speed;
  DateTime? eta;

  bool get active => status == 'downloading' || status == 'paused';
  double? get progress => total != null && total! > 0
      ? (downloaded / total!).clamp(0, 1).toDouble()
      : null;

  void apply(Data data) {
    status = data['status'] as String? ?? status;
    total = data['total_size_bytes'] as num? ?? total;
    downloaded =
        data['downloaded_bytes'] as num? ??
        (status == 'completed' ? total ?? downloaded : downloaded);
    speed = status == 'downloading' ? data['bytes_per_second'] as num? : null;
    eta = DateTime.tryParse(data['estimated_completion'] as String? ?? '');
  }

  Data toJson() => {'job_id': jobId, 'name': name, 'total': ?total};
}

/// Model state for one LM Studio connection. It outlives the page so loads and
/// download jobs stay tracked while the user is elsewhere in the app.
class LmStudioManager extends ChangeNotifier {
  LmStudioManager({
    required this.connection,
    required this.refresh,
    this.isActive = _always,
    this.storageKey,
    this.pollEvery = const Duration(seconds: 2),
    http.Client? client,
  }) : _http = client ?? http.Client() {
    unawaited(_restore());
  }

  static bool _always() => true;
  static final _shared = Expando<Map<String, LmStudioManager>>();

  static LmStudioManager of(Session session, String connectionId) {
    Data? find() =>
        session.device.where((c) => c['id'] == connectionId).firstOrNull;
    return (_shared[session] ??= {}).putIfAbsent(
      connectionId,
      () => LmStudioManager(
        connection: () =>
            find() ?? (throw const OakError('This connection was removed.')),
        refresh: () async {
          final c = find();
          if (c != null) await session.connection({...c}, refresh: true);
        },
        isActive: () =>
            FirebaseAuth.instance.currentUser?.uid == session.user.uid &&
            find() != null,
        storageKey: 'lm-downloads-$connectionId',
      ),
    );
  }

  final Data Function() connection;
  final Future<void> Function() refresh;
  final bool Function() isActive;
  final String? storageKey;
  final Duration pollEvery;
  final http.Client _http;

  List<Data> models = [];
  bool loading = false, loaded = false, _disposed = false;
  String? error;
  final busy = <String>{};
  final starting = <String>{};
  final downloads = <LmDownload>[];
  Timer? _timer;
  bool _polling = false;
  int _misses = 0;

  /// True while LM Studio can't be reached to check a running download.
  bool get reconnecting => _misses > 0;

  LmStudioClient get _client => LmStudioClient(connection(), client: _http);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> reload() async {
    if (loading) return;
    loading = true;
    error = null;
    _changed();
    try {
      models = await _client.models();
      loaded = true;
    } catch (e) {
      error = friendly(e);
    } finally {
      loading = false;
      _changed();
    }
  }

  /// The change already happened in LM Studio, so a failed refresh of the chat
  /// model list is reported separately from a failed action.
  Future<void> _sync() async {
    await reload();
    try {
      await refresh();
    } catch (e) {
      throw OakError(
        'LM Studio finished, but the chat model list didn’t refresh. ${friendly(e)}',
      );
    }
  }

  Future<void> _exclusive(String key, Future<void> Function() action) async {
    if (!busy.add(key)) return;
    _changed();
    try {
      await action();
      await _sync();
    } finally {
      busy.remove(key);
      _changed();
    }
  }

  Future<void> load(String key, [Data options = const {}]) =>
      _exclusive(key, () => _client.load(key, options));

  Future<void> unload(String key, String instanceId) =>
      _exclusive(key, () => _client.unload(instanceId));

  /// Returns true when the model was already on the computer.
  Future<bool> download(HubVariant variant) async {
    final id = '${variant.repo}/${variant.quantization ?? ''}';
    if (!starting.add(id)) return false;
    _changed();
    try {
      final data = await _client.download(
        'https://huggingface.co/${variant.repo}',
        quantization: variant.quantization,
      );
      final job = data['job_id'];
      if (data['status'] == 'already_downloaded' || job is! String) {
        if (data['status'] == 'failed') {
          throw const OakError('LM Studio couldn’t start this download.');
        }
        await _sync();
        return true;
      }
      downloads.removeWhere((d) => d.jobId == job);
      final item = LmDownload(
        jobId: job,
        name: '${variant.repo.split('/').last} · ${variant.label}',
        total: variant.size,
      )..apply(data);
      downloads.insert(0, item);
      await _persist();
      if (item.status == 'completed') {
        await _sync();
      } else {
        _schedule(pollEvery);
      }
      return false;
    } finally {
      starting.remove(id);
      _changed();
    }
  }

  void dismiss(LmDownload item) {
    downloads.remove(item);
    unawaited(_persist());
    _changed();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_disposed || !downloads.any((d) => d.active)) return;
    _timer = Timer(delay, () => unawaited(poll()));
  }

  Future<void> poll() async {
    if (_polling || _disposed) return;
    if (!isActive()) {
      _timer?.cancel();
      return;
    }
    _polling = true;
    var finished = false;
    var missed = false;
    try {
      for (final item in downloads.where((d) => d.active).toList()) {
        try {
          item.apply(await _client.downloadStatus(item.jobId));
          finished = finished || item.status == 'completed';
        } on LmStudioError catch (e) {
          // LM Studio forgets jobs when it restarts.
          if (e.status == 404) {
            item.status = 'unknown';
          } else {
            missed = true;
          }
        } catch (_) {
          missed = true;
        }
      }
      _misses = missed ? _misses + 1 : 0;
      _changed();
      await _persist();
      if (finished) {
        try {
          await _sync();
        } catch (e) {
          error = friendly(e);
        }
      }
    } finally {
      _polling = false;
      _changed();
      _schedule(missed ? pollEvery * (_misses + 1).clamp(2, 15) : pollEvery);
    }
  }

  /// Job storage is best effort; without it a download still finishes in LM
  /// Studio and only its progress row is lost when the app restarts.
  Future<void> _persist() async {
    final key = storageKey;
    if (key == null) return;
    try {
      await SharedPreferencesAsync().setString(
        key,
        jsonEncode([
          for (final d in downloads)
            if (d.active) d.toJson(),
        ]),
      );
    } catch (_) {}
  }

  Future<void> _restore() async {
    final key = storageKey;
    if (key == null) return;
    try {
      final saved = await SharedPreferencesAsync().getString(key);
      if (saved == null || _disposed) return;
      for (final row in List<Data>.from(jsonDecode(saved))) {
        final item = LmDownload.fromJson(row);
        if (!downloads.any((d) => d.jobId == item.jobId)) downloads.add(item);
      }
      _changed();
      if (downloads.any((d) => d.active)) await poll();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _http.close();
    super.dispose();
  }
}

/// One downloadable quantization, with split files added together.
class HubVariant {
  const HubVariant({
    required this.repo,
    required this.label,
    required this.size,
    this.quantization,
    this.parts = 1,
    this.blocked,
  });
  final String repo;
  final String label;
  final int size;
  final String? quantization;
  final int parts;

  /// Why LM Studio can't be asked for exactly this file.
  final String? blocked;
}

class HubRepo {
  const HubRepo(this.id, this.variants, {this.license, this.vision = false});
  final String id;
  final List<HubVariant> variants;
  final String? license;
  final bool vision;

  static final _split = RegExp(r'-(\d{5})-of-(\d{5})$');
  static final _quant = RegExp(
    r'(?:^|[-._/])((?:UD-)?(?:I?Q\d(?:_[A-Z0-9]+)*|BF16|FP?16|FP?32|MXFP\d+(?:_[A-Z]+)*|TQ\d(?:_\d+)?))$',
    caseSensitive: false,
  );

  static String? quantizationOf(String stem) =>
      _quant.firstMatch(stem)?.group(1)?.toUpperCase();

  factory HubRepo.parse(String id, Data data, {required bool mlx}) {
    final files = [
      for (final f in data['siblings'] as List? ?? const [])
        if (f['rfilename'] is String && f['size'] is int)
          (name: f['rfilename'] as String, size: f['size'] as int),
    ];
    final license = data['cardData']?['license']?.toString();
    if (mlx) {
      final weights = files.any((f) => f.name.endsWith('.safetensors'));
      final bits = data['config']?['quantization_config']?['bits'];
      return HubRepo(id, [
        if (weights)
          HubVariant(
            repo: id,
            label: bits is int ? '$bits-bit MLX' : 'MLX',
            size: files.fold(0, (sum, f) => sum + f.size),
          ),
      ], license: license);
    }
    final groups = <String, ({int size, int found, int expected})>{};
    var vision = false;
    for (final f in files) {
      final name = f.name.toLowerCase();
      if (!name.endsWith('.gguf')) continue;
      if (name.contains('mmproj')) {
        vision = true;
        continue;
      }
      if (name.contains('imatrix')) continue;
      var stem = f.name.substring(0, f.name.length - 5);
      final split = _split.firstMatch(stem);
      if (split != null) stem = stem.substring(0, split.start);
      final old = groups[stem];
      groups[stem] = (
        size: (old?.size ?? 0) + f.size,
        found: (old?.found ?? 0) + 1,
        expected: split == null ? 1 : int.parse(split.group(2)!),
      );
    }
    final seen = <String?, int>{};
    for (final stem in groups.keys) {
      seen.update(quantizationOf(stem), (n) => n + 1, ifAbsent: () => 1);
    }
    final variants = [
      for (final MapEntry(key: stem, value: g) in groups.entries)
        HubVariant(
          repo: id,
          label: seen[quantizationOf(stem)] == 1
              ? quantizationOf(stem) ?? stem.split('/').last
              : stem.split('/').last,
          size: g.size,
          quantization: quantizationOf(stem),
          parts: g.found,
          blocked: g.found != g.expected
              ? 'Some parts of this file are missing'
              : quantizationOf(stem) == null && groups.length > 1
              ? 'Quantization not recognized'
              : seen[quantizationOf(stem)]! > 1
              ? 'Several files share this quantization'
              : null,
        ),
    ]..sort((a, b) => a.size.compareTo(b.size));
    return HubRepo(id, variants, license: license, vision: vision);
  }

  String? get sizeRange => variants.isEmpty
      ? null
      : variants.length == 1
      ? modelBytes(variants.first.size)
      : '${modelBytes(variants.first.size)} – ${modelBytes(variants.last.size)}';
}

class HubClient {
  HubClient([http.Client? client]) : _http = client ?? http.Client();
  final http.Client _http;
  final _repos = <String, Future<HubRepo>>{};

  static final _id = RegExp(r'^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$');

  Future<http.Response> _get(Uri url) async {
    try {
      final response = await _http
          .get(url)
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) return response;
      throw OakError(
        response.statusCode == 429
            ? 'Hugging Face is limiting requests. Wait a few minutes and retry.'
            : 'Hugging Face returned HTTP ${response.statusCode}. Try again later.',
      );
    } on TimeoutException {
      throw const OakError('Hugging Face took too long to respond. Retry.');
    } on http.ClientException {
      throw const OakError(
        'Could not open Hugging Face. Check your network and retry.',
      );
    }
  }

  Future<({List<Data> rows, Uri? next})> search({
    String term = '',
    String? author,
    String sort = 'downloads',
    bool mlx = false,
    Uri? page,
  }) async {
    final response = await _get(
      page ??
          Uri.https('huggingface.co', '/api/models', {
            'filter': mlx ? 'mlx' : 'gguf',
            'sort': sort,
            'direction': '-1',
            'limit': '30',
            if (term.trim().isNotEmpty) 'search': term.trim(),
            'author': ?author,
            'expand[]': [
              'downloads',
              'likes',
              'lastModified',
              'gated',
              'private',
              mlx ? 'safetensors' : 'gguf',
            ],
          }),
    );
    final link = RegExp(
      r'<([^>]+)>;\s*rel="next"',
    ).firstMatch(response.headers['link'] ?? '')?.group(1);
    final next = Uri.tryParse(link ?? '');
    return (
      rows: [
        for (final row in List<Data>.from(
          jsonDecode(utf8.decode(response.bodyBytes)),
        ))
          if (row['private'] != true &&
              (row['gated'] == false || row['gated'] == null) &&
              _id.hasMatch(row['id'] as String? ?? ''))
            row,
      ],
      next: next?.scheme == 'https' && next?.host == 'huggingface.co'
          ? next
          : null,
    );
  }

  Future<HubRepo> repo(String id, {required bool mlx}) {
    final key = '$mlx/$id';
    return _repos[key] ??= _load(id, mlx).onError<Object>((e, stack) {
      unawaited(_repos.remove(key));
      return Future<HubRepo>.error(e, stack);
    });
  }

  Future<HubRepo> _load(String id, bool mlx) async {
    final response = await _get(
      Uri.https('huggingface.co', '/api/models/$id', {'blobs': 'true'}),
    );
    return HubRepo.parse(
      id,
      jsonDecode(utf8.decode(response.bodyBytes)) as Data,
      mlx: mlx,
    );
  }

  void close() => _http.close();
}

/// Browse, download, load and unload the models of a direct LM Studio server.
class LmStudioPage extends StatelessWidget {
  const LmStudioPage({
    super.key,
    required this.session,
    required this.connectionId,
  });
  final Session session;
  final String connectionId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final connection = session.device
          .where((c) => c['id'] == connectionId)
          .firstOrNull;
      if (connection == null) {
        return Scaffold(
          appBar: AppBar(title: const Text('LM Studio')),
          body: const _Message(
            'Connect directly to LM Studio to manage its models from this device.',
          ),
        );
      }
      return LmStudioView(
        key: ValueKey(connectionId),
        title: connection['name'] as String,
        manager: LmStudioManager.of(session, connectionId),
      );
    },
  );
}

class LmStudioView extends StatefulWidget {
  const LmStudioView({
    super.key,
    required this.title,
    required this.manager,
    this.hub,
  });
  final String title;
  final LmStudioManager manager;
  final HubClient? hub;

  @override
  State<LmStudioView> createState() => _LmStudioViewState();
}

class _LmStudioViewState extends State<LmStudioView> {
  late final _hub = widget.hub ?? HubClient();
  LmStudioManager get _manager => widget.manager;

  @override
  void initState() {
    super.initState();
    unawaited(_manager.reload());
  }

  @override
  void dispose() {
    if (widget.hub == null) _hub.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        centerTitle: true,
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Installed'),
            Tab(text: 'Discover'),
          ],
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: TabBarView(
              children: [
                _Installed(manager: _manager),
                _Discover(manager: _manager, hub: _hub),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

Future<void> _attempt(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) _tell(context, friendly(e));
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {this.strong = false});
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: strong ? colors.primary : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: strong ? colors.onPrimary : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.children, this.onTap});
  final List<Widget> children;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}

const _titleStyle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

class _Downloads extends StatelessWidget {
  const _Downloads(this.manager);
  final LmStudioManager manager;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (final d in manager.downloads)
          _Tile(
            children: [
              Row(
                children: [
                  Expanded(child: Text(d.name, style: _titleStyle)),
                  if (!d.active)
                    IconButton(
                      tooltip: 'Dismiss ${d.name}',
                      onPressed: () => manager.dismiss(d),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (d.active)
                LinearProgressIndicator(
                  value: d.progress,
                  semanticsLabel: 'Downloading ${d.name}',
                ),
              const SizedBox(height: 6),
              Text(
                [
                  if (d.active && manager.reconnecting)
                    'Reconnecting to LM Studio'
                  else
                    switch (d.status) {
                      'downloading' => 'Downloading on your computer',
                      'paused' => 'Paused in LM Studio',
                      'completed' => 'Downloaded',
                      'failed' => 'Download failed. Check LM Studio, then try again.',
                      _ =>
                        'LM Studio no longer reports this download. Refresh to see if it finished.',
                    },
                  if (d.active && d.total != null)
                    '${modelBytes(d.downloaded)} of ${modelBytes(d.total!)}',
                  if (d.speed != null) '${modelBytes(d.speed!)}/s',
                  if (d.active && d.eta != null)
                    'done about ${TimeOfDay.fromDateTime(d.eta!.toLocal()).format(context)}',
                ].join(' · '),
                style: TextStyle(
                  color: d.status == 'failed'
                      ? colors.error
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Installed extends StatefulWidget {
  const _Installed({required this.manager});
  final LmStudioManager manager;

  @override
  State<_Installed> createState() => _InstalledState();
}

class _InstalledState extends State<_Installed>
    with AutomaticKeepAliveClientMixin {
  bool _bySize = false;
  LmStudioManager get _manager => widget.manager;

  @override
  bool get wantKeepAlive => true;

  Future<void> _load(Data model) async {
    final options = await showModalBottomSheet<Data>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => LoadOptions(model: model),
    );
    if (options == null || !mounted) return;
    await _attempt(
      context,
      () => _manager.load(model['key'] as String, options),
    );
  }

  Widget _model(Data m) {
    final colors = Theme.of(context).colorScheme;
    final key = m['key'] as String;
    final instances = (m['loaded_instances'] as List? ?? const []).cast<Data>();
    final capabilities = m['capabilities'] as Map?;
    final context_ = m['max_context_length'];
    final busy = _manager.busy.contains(key);
    return _Tile(
      children: [
        Text(m['display_name'] as String? ?? key, style: _titleStyle),
        Text(key, style: TextStyle(color: colors.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (instances.isNotEmpty) const _Badge('Loaded', strong: true),
            if (m['size_bytes'] is num) _Badge(modelBytes(m['size_bytes'])),
            if (m['params_string'] is String) _Badge(m['params_string']),
            if (m['quantization']?['name'] is String)
              _Badge(m['quantization']['name']),
            if (context_ is num) _Badge('${_count(context_)} context'),
            if (m['format'] is String)
              _Badge((m['format'] as String).toUpperCase()),
            if (capabilities?['vision'] == true) const _Badge('Vision'),
            if (capabilities?['trained_for_tool_use'] == true)
              const _Badge('Tools'),
            if (capabilities?['reasoning'] != null) const _Badge('Reasoning'),
            if (m['type'] == 'embedding') const _Badge('Embedding'),
          ],
        ),
        const SizedBox(height: 6),
        if (busy) ...[
          const LinearProgressIndicator(semanticsLabel: 'Updating model'),
          const SizedBox(height: 6),
          const Text('Working in LM Studio. Large models can take minutes.'),
        ] else ...[
          for (final i in instances)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  [
                    if (i['id'] != key) i['id'],
                    if (i['config']?['context_length'] is num)
                      'Running with ${_count(i['config']['context_length'])} context'
                    else
                      'Running',
                  ].join(' · '),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
                TextButton(
                  onPressed: () => _attempt(
                    context,
                    () => _manager.unload(key, i['id'] as String),
                  ),
                  child: const Text('Unload'),
                ),
              ],
            ),
          if (instances.isEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonal(
                onPressed: () => _load(m),
                child: const Text('Load'),
              ),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final models = [..._manager.models]
          ..sort(
            _bySize
                ? (a, b) => ((b['size_bytes'] as num?) ?? 0).compareTo(
                    (a['size_bytes'] as num?) ?? 0,
                  )
                : (a, b) => '${a['display_name'] ?? a['key']}'
                      .toLowerCase()
                      .compareTo(
                        '${b['display_name'] ?? b['key']}'.toLowerCase(),
                      ),
          );
        final total = models.fold<num>(
          0,
          (sum, m) => sum + ((m['size_bytes'] as num?) ?? 0),
        );
        return RefreshIndicator(
          onRefresh: _manager.reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
            children: [
              _Downloads(_manager),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text('${models.length} models · ${modelBytes(total)}'),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _Sort<bool>(
                        value: _bySize,
                        options: const {false: 'Name', true: 'Largest'},
                        onChanged: (v) => setState(() => _bySize = v),
                      ),
                      IconButton(
                        tooltip: 'Refresh models',
                        onPressed: _manager.loading ? null : _manager.reload,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_manager.loading && !_manager.loaded)
                const LinearProgressIndicator(semanticsLabel: 'Loading models'),
              if (_manager.error != null)
                _Message(_manager.error!, onRetry: _manager.reload)
              else if (_manager.loaded && models.isEmpty)
                const _Message(
                  'No models in LM Studio yet. Find one in Discover.',
                ),
              for (final m in models)
                if (m['key'] is String) _model(m),
            ],
          ),
        );
      },
    );
  }
}

class _Sort<T extends Object> extends StatelessWidget {
  const _Sort({
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: 'Sort by',
    initialValue: value,
    onSelected: onChanged,
    itemBuilder: (_) => [
      for (final MapEntry(:key, :value) in options.entries)
        PopupMenuItem(value: key, child: Text(value)),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.sort_rounded, size: 20),
          const SizedBox(width: 6),
          Flexible(child: Text(options[value]!)),
        ],
      ),
    ),
  );
}

/// Pops the request fields the user changed; anything left alone is omitted so
/// LM Studio keeps its own default.
class LoadOptions extends StatefulWidget {
  const LoadOptions({super.key, required this.model});
  final Data model;

  @override
  State<LoadOptions> createState() => _LoadOptionsState();
}

class _LoadOptionsState extends State<LoadOptions> {
  final _context = TextEditingController();
  final _batch = TextEditingController();
  final _experts = TextEditingController();
  bool? _flash, _kv;
  String? _error;

  @override
  void dispose() {
    _context.dispose();
    _batch.dispose();
    _experts.dispose();
    super.dispose();
  }

  void _submit() {
    final max = widget.model['max_context_length'];
    final length = int.tryParse(_context.text);
    if (_context.text.isNotEmpty &&
        (length == null || length < 1 || max is num && length > max)) {
      setState(
        () => _error = max is num
            ? 'Enter a number from 1 to $max.'
            : 'Enter a positive number.',
      );
      return;
    }
    int? positive(TextEditingController c) {
      final n = int.tryParse(c.text);
      return n != null && n > 0 ? n : null;
    }

    Navigator.pop<Data>(context, {
      'context_length': ?length,
      'eval_batch_size': ?positive(_batch),
      'num_experts': ?positive(_experts),
      'flash_attention': ?_flash,
      'offload_kv_cache_to_gpu': ?_kv,
    });
  }

  Widget _number(
    TextEditingController controller,
    String label, {
    String? helper,
    String? error,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: label,
        hintText: 'LM Studio default',
        helperText: helper,
        helperMaxLines: 3,
        errorText: error,
        errorMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _choice(String label, bool? value, ValueChanged<bool?> changed) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: DropdownButtonFormField<String>(
          initialValue: value == null ? 'default' : '$value',
          isExpanded: true,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(
              value: 'default',
              child: Text('LM Studio default', overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(value: 'true', child: Text('On')),
            DropdownMenuItem(value: 'false', child: Text('Off')),
          ],
          onChanged: (v) => changed(v == 'default' ? null : v == 'true'),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    final max = m['max_context_length'];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Load ${m['display_name'] ?? m['key']}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 18),
          _number(
            _context,
            'Context length',
            helper: [
              if (max is num) 'Up to $max tokens.',
              'A longer context uses more memory.',
            ].join(' '),
            error: _error,
          ),
          // LM Studio applies these to its llama.cpp engine only.
          if (m['format'] == 'gguf' && m['type'] != 'embedding')
            ExpansionTile(
              title: const Text('Advanced'),
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              childrenPadding: const EdgeInsets.only(top: 8),
              children: [
                _choice(
                  'Flash attention',
                  _flash,
                  (v) => setState(() => _flash = v),
                ),
                _choice(
                  'Keep KV cache on GPU',
                  _kv,
                  (v) => setState(() => _kv = v),
                ),
                _number(_batch, 'Evaluation batch size'),
                _number(
                  _experts,
                  'Number of experts',
                  helper: 'Mixture-of-experts models only.',
                ),
              ],
            ),
          const SizedBox(height: 8),
          FilledButton(onPressed: _submit, child: const Text('Load model')),
        ],
      ),
    );
  }
}

class _Discover extends StatefulWidget {
  const _Discover({required this.manager, required this.hub});
  final LmStudioManager manager;
  final HubClient hub;

  @override
  State<_Discover> createState() => _DiscoverState();
}

class _DiscoverState extends State<_Discover>
    with AutomaticKeepAliveClientMixin {
  final _term = TextEditingController();
  List<Data> _rows = [];
  Uri? _next;
  String? _author, _error;
  String _sort = 'downloads';
  bool _mlx = false, _loading = false;
  int _request = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  @override
  void dispose() {
    _request++;
    _term.dispose();
    super.dispose();
  }

  Future<void> _search({Uri? page}) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      if (page == null) _rows = [];
    });
    try {
      final found = await widget.hub.search(
        term: _term.text,
        author: _author,
        sort: _sort,
        mlx: _mlx,
        page: page,
      );
      if (request != _request) return;
      _rows = [..._rows, ...found.rows];
      _next = found.next;
    } catch (e) {
      if (request != _request) return;
      _error = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _open(Data row) async {
    final author = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _RepoPage(
          id: row['id'] as String,
          mlx: _mlx,
          hub: widget.hub,
          manager: widget.manager,
        ),
      ),
    );
    if (author == null || !mounted) return;
    _author = author;
    _term.clear();
    await _search();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final header = <Widget>[
      ListenableBuilder(
        listenable: widget.manager,
        builder: (_, _) => _Downloads(widget.manager),
      ),
      TextField(
        controller: _term,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _search(),
        decoration: InputDecoration(
          hintText: 'Search Hugging Face',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            tooltip: 'Search models',
            icon: const Icon(Icons.search_rounded),
            onPressed: _search,
          ),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (value, label) in const [(false, 'GGUF'), (true, 'MLX')])
            ChoiceChip(
              label: Text(label),
              selected: _mlx == value,
              onSelected: (_) {
                _mlx = value;
                _search();
              },
            ),
          if (_author != null)
            InputChip(
              label: Text('By $_author'),
              onDeleted: () {
                _author = null;
                _search();
              },
            ),
          _Sort<String>(
            value: _sort,
            options: const {
              'downloads': 'Most downloads',
              'likes': 'Most likes',
              'lastModified': 'Recently updated',
            },
            onChanged: (v) {
              _sort = v;
              _search();
            },
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        _mlx
            ? 'MLX models run only on Macs with Apple silicon. Downloads are saved on the computer running LM Studio.'
            : 'Downloads are saved on the computer running LM Studio.',
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
    ];
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      itemCount: _rows.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: header,
          );
        }
        if (i <= _rows.length) {
          final row = _rows[i - 1];
          return _RepoTile(
            key: ValueKey(row['id']),
            row: row,
            mlx: _mlx,
            hub: widget.hub,
            onTap: () => _open(row),
          );
        }
        if (_loading) {
          return const LinearProgressIndicator(
            semanticsLabel: 'Loading models',
          );
        }
        if (_error != null) return _Message(_error!, onRetry: _search);
        if (_rows.isEmpty) return const _Message('No matching models.');
        return _next == null
            ? const SizedBox.shrink()
            : TextButton(
                onPressed: () => _search(page: _next),
                child: const Text('Show more'),
              );
      },
    );
  }
}

/// The search listing has no file sizes, so each visible row looks its own up.
class _RepoTile extends StatefulWidget {
  const _RepoTile({
    super.key,
    required this.row,
    required this.mlx,
    required this.hub,
    required this.onTap,
  });
  final Data row;
  final bool mlx;
  final HubClient hub;
  final VoidCallback onTap;

  @override
  State<_RepoTile> createState() => _RepoTileState();
}

class _RepoTileState extends State<_RepoTile> {
  late final _repo = widget.hub.repo(
    widget.row['id'] as String,
    mlx: widget.mlx,
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final row = widget.row;
    final id = row['id'] as String;
    final params = row['gguf']?['total'];
    final updated = DateTime.tryParse(row['lastModified'] as String? ?? '');
    return _Tile(
      onTap: widget.onTap,
      children: [
        Text(id.split('/').last, style: _titleStyle),
        Text(
          id.split('/').first,
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        FutureBuilder(
          future: _repo,
          builder: (context, snapshot) => Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (snapshot.data?.sizeRange != null)
                _Badge(snapshot.data!.sizeRange!, strong: true),
              if ((snapshot.data?.variants.length ?? 0) > 1)
                _Badge('${snapshot.data!.variants.length} sizes'),
              if (params is num && params >= 1e6)
                _Badge('${_params(params)} params'),
              if (snapshot.data?.vision == true) const _Badge('Vision'),
              if (row['downloads'] is num)
                _Badge('${_count(row['downloads'])} downloads'),
              if (row['likes'] is num) _Badge('${_count(row['likes'])} likes'),
              if (updated != null)
                _Badge(
                  'Updated ${MaterialLocalizations.of(context).formatShortDate(updated.toLocal())}',
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RepoPage extends StatefulWidget {
  const _RepoPage({
    required this.id,
    required this.mlx,
    required this.hub,
    required this.manager,
  });
  final String id;
  final bool mlx;
  final HubClient hub;
  final LmStudioManager manager;

  @override
  State<_RepoPage> createState() => _RepoPageState();
}

class _RepoPageState extends State<_RepoPage> {
  late Future<HubRepo> _repo = widget.hub.repo(widget.id, mlx: widget.mlx);

  Future<void> _download(HubVariant variant, String? license) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download to your computer?'),
        scrollable: true,
        content: Text(
          '${widget.id}\n${variant.label} · ${modelBytes(variant.size)}\n'
          'License · ${license ?? 'Check the model card'}\n\n'
          'LM Studio saves this model on its computer. To cancel after it starts, use LM Studio.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _attempt(context, () async {
      final existing = await widget.manager.download(variant);
      if (mounted) {
        _tell(
          context,
          existing
              ? 'This model is already on your computer.'
              : 'Download started in LM Studio.',
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final author = widget.id.split('/').first;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.id.split('/').last,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: FutureBuilder(
              future: _repo,
              builder: (context, snapshot) {
                final repo = snapshot.data;
                if (snapshot.hasError) {
                  return _Message(
                    friendly(snapshot.error),
                    onRetry: () => setState(
                      () => _repo = widget.hub.repo(
                        widget.id,
                        mlx: widget.mlx,
                      ),
                    ),
                  );
                }
                if (repo == null) {
                  return const Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Loading sizes',
                    ),
                  );
                }
                return ListenableBuilder(
                  listenable: widget.manager,
                  builder: (context, _) => ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      Text(
                        'License · ${repo.license ?? 'Check the model card'}',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: () => launchUrl(
                              Uri.https('huggingface.co', '/${widget.id}'),
                            ),
                            icon: const Icon(
                              Icons.open_in_new_rounded,
                              size: 18,
                            ),
                            label: const Text('Model card'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context, author),
                            child: Text('More from $author'),
                          ),
                        ],
                      ),
                      _Downloads(widget.manager),
                      if (repo.variants.isEmpty)
                        const _Message('No downloadable model files here.'),
                      for (final v in repo.variants)
                        _Tile(
                          children: [
                            Text(v.label, style: _titleStyle),
                            const SizedBox(height: 4),
                            Text(
                              [
                                modelBytes(v.size),
                                if (v.parts > 1) '${v.parts} files',
                                ?v.blocked,
                              ].join(' · '),
                              style: TextStyle(color: colors.onSurfaceVariant),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: FilledButton.tonal(
                                onPressed:
                                    v.blocked != null ||
                                        widget.manager.starting.contains(
                                          '${v.repo}/${v.quantization ?? ''}',
                                        )
                                    ? null
                                    : () => _download(v, repo.license),
                                child: const Text('Download'),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
