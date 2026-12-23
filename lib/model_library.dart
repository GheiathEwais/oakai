import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'document.dart';
import 'model_downloads.dart';
import 'session.dart';

String fileSize(int size) => size >= 1073741824
    ? '${(size / 1073741824).toStringAsFixed(2)} GiB'
    : '${(size / 1048576).toStringAsFixed(1)} MiB';

/// 42293579 → 42.3M
String compactCount(int count) {
  for (final (unit, suffix) in [(1000000000, 'B'), (1000000, 'M'), (1000, 'K')]) {
    // Round first so 999,999 becomes 1M rather than 1000K.
    if (count >= unit * .9995) {
      final value = count / unit;
      return '${value.toStringAsFixed(value < 99.95 ? 1 : 0).replaceFirst(RegExp(r'\.0$'), '')}$suffix';
    }
  }
  return '$count';
}

/// The quantization in a GGUF filename, such as Q4_K_M or IQ2_XXS.
String? quantLabel(String file) => RegExp(
  r'(?:^|[-._/])((?:UD-)?(?:I?Q[1-8](?:_[A-Z0-9]+)*|TQ[12]_0|BF16|F(?:P)?(?:16|32)))(?=[-.]|$)',
  caseSensitive: false,
).allMatches(file).lastOrNull?.group(1)?.toUpperCase();

/// The files Oakai can install from a repository's listing, smallest first.
/// Split models and vision adapters are left out.
List<Data> installableFiles(Iterable<dynamic> siblings) =>
    [
      for (final item in siblings)
        if (item case {
          'rfilename': final String name,
          'size': final int size,
          'lfs': {'sha256': final String sha256},
        } when size > 24 &&
            name.toLowerCase().endsWith('.gguf') &&
            !name
                .split('/')
                .any((part) => part == '..' || part == '.' || part.isEmpty) &&
            !RegExp(
              r'mmproj|-[0-9]{5}-of-[0-9]{5}\.gguf$',
              caseSensitive: false,
            ).hasMatch(name) &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256))
          Data.from(item),
    ]..sort((a, b) => (a['size'] as int).compareTo(b['size'] as int));

String sizeRange(List<Data> files) {
  if (files.isEmpty) return 'No single-file downloads';
  final small = fileSize(files.first['size']), big = fileSize(files.last['size']);
  final count = '${files.length} ${files.length == 1 ? 'file' : 'files'}';
  return '$count · ${small == big ? small : '$small – $big'}';
}

/// Weights plus rough working space. Real use depends on context length.
bool mayNotFit(int size, int? memory) =>
    memory != null && size + 512 * 1024 * 1024 > memory;

class ModelLibrary extends StatefulWidget {
  const ModelLibrary({super.key, required this.session});
  final Session session;
  @override
  State<ModelLibrary> createState() => _ModelLibraryState();
}

class _ModelLibraryState extends State<ModelLibrary> {
  final search = TextEditingController();
  final filter = TextEditingController();
  final catalog = http.Client();
  final _details = <String, Future<Data>>{};
  final _queue = <Completer<void>>[];
  int _loadingDetails = 0;
  List<Data> results = [];
  String? repository, revision, license, error;
  String order = 'downloads';
  bool largestFirst = false;
  int operation = 0;
  bool loading = false;
  late String? _installed = downloads.lastInstalled;
  Session get s => widget.session;
  ModelDownloads get downloads => s.downloads;

  @override
  void initState() {
    super.initState();
    downloads.addListener(_announce);
    s.refreshModels();
    browse();
  }

  @override
  void dispose() {
    downloads.removeListener(_announce);
    catalog.close();
    search.dispose();
    filter.dispose();
    super.dispose();
  }

  void _announce() {
    final name = downloads.lastInstalled;
    if (!mounted || name == null || name == _installed) return;
    _installed = name;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$name is ready. Choose it in a new chat.')),
    );
  }

  Uri hub(String path, [Map<String, String>? query]) =>
      Uri.https('huggingface.co', path, query);

  Future<dynamic> _get(Uri url) async {
    final response = await catalog.get(url).timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw const OakError(
        'Could not browse public models. Check your connection or try again later.',
      );
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  /// One repository's listing. The search results carry no file sizes, so
  /// visible rows ask for them here, two at a time, and opening one reuses it.
  Future<Data> _detail(String repo) => _details[repo] ??= () async {
    if (_loadingDetails >= 2) {
      final turn = Completer<void>();
      _queue.add(turn);
      await turn.future;
    }
    _loadingDetails++;
    try {
      return await _get(hub('/api/models/$repo', {'blobs': 'true'})) as Data;
    } catch (_) {
      _details.remove(repo)?.ignore();
      rethrow;
    } finally {
      _loadingDetails--;
      if (_queue.isNotEmpty) _queue.removeAt(0).complete();
    }
  }();

  Future<void> browse([String? repo]) async {
    final key = ++operation;
    final term = search.text.trim();
    setState(() {
      error = null;
      results = [];
      repository = repo;
      revision = null;
      license = null;
      loading = true;
      filter.clear();
    });
    try {
      if (repo == null) {
        final data = await _get(
          hub('/api/models', {
            'filter': 'gguf',
            'sort': order,
            'direction': '-1',
            'limit': '40',
            if (term.isNotEmpty) 'search': term,
          }),
        );
        if (!mounted || operation != key) return;
        results = List<Data>.from(data)
            .where(
              (m) =>
                  m['private'] != true &&
                  (m['gated'] == false || m['gated'] == null) &&
                  RegExp(
                    r'^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$',
                  ).hasMatch(m['id'] ?? ''),
            )
            .toList();
      } else {
        final data = await _detail(repo);
        if (!mounted || operation != key) return;
        revision = data['sha'];
        if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(revision ?? '')) {
          throw const OakError('Missing model revision.');
        }
        if (data['gated'] != false && data['gated'] != null) {
          throw const OakError(
            'This model needs approval on Hugging Face, so Oakai can’t download it.',
          );
        }
        license = data['cardData']?['license']?.toString();
        results = installableFiles(data['siblings'] as List);
      }
    } catch (e) {
      if (!mounted || operation != key) return;
      error = e is OakError
          ? e.message
          : 'Could not open Hugging Face. Check your network and retry.';
    } finally {
      if (mounted && operation == key) setState(() => loading = false);
    }
  }

  Future<bool> confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> run(Future<void> Function() task) async {
    setState(() => error = null);
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
  }

  Future<void> download(Data file) async {
    final repo = repository!, commit = revision!;
    final path = file['rfilename'] as String;
    final name = path.split('/').last;
    final size = file['size'] as int;
    final memory = downloads.memory;
    final ok = await confirm(
      'Download model?',
      [
        '$name\n${fileSize(size)} on this device\nLicense · ${license ?? 'Check the model card'}',
        if (mayNotFit(size, memory))
          'This device has ${fileSize(memory!)} of memory, so this model may not run.'
        else
          'Allow at least ${fileSize(size + 512 * 1024 * 1024)} of free memory as a rough starting point. Actual use depends on the model and context.',
        'Some GGUF architectures may not run on this device.',
        downloads.inBackground
            ? 'The download continues if you leave Oakai, and uses mobile data when Wi-Fi is off.'
            : 'Keep Oakai open until the download finishes.',
      ].join('\n\n'),
      'Download',
    );
    if (!ok) return;
    await downloads.download(
      name: name,
      size: size,
      repo: repo,
      revision: commit,
      path: path,
      sha256: file['lfs']['sha256'],
    );
  }

  Future<void> import() async {
    final picked = await Document.choose(
      type: const XTypeGroup(
        label: 'GGUF',
        extensions: ['gguf'],
        mimeTypes: ['application/octet-stream', 'application/x-gguf'],
      ),
    );
    if (picked == null || !mounted) return;
    if (!picked.name.toLowerCase().endsWith('.gguf')) {
      throw const OakError('Choose a GGUF file.');
    }
    if (!await confirm(
      'Import model?',
      '${picked.name}\n${fileSize(picked.size)}\n\nImport only files from a source you trust. A copy stays on this device. Keep Oakai open until it finishes.',
      'Import',
    )) {
      return;
    }
    await downloads.import(
      name: picked.name,
      size: picked.size,
      open: picked.openRead,
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );

  Widget _sorts<T>(Map<T, String> options, T value, ValueChanged<T> pick) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final option in options.entries)
              ChoiceChip(
                label: Text(option.value),
                selected: option.key == value,
                onSelected: (_) => pick(option.key),
              ),
          ],
        ),
      );

  List<Widget> _home() => [
    _heading('On this device'),
    if (s.installed.isEmpty)
      const Text('No models installed yet.')
    else
      Text(
        '${s.installed.length} installed · ${fileSize(s.installed.fold(0, (sum, m) => sum + (m['size'] as int)))}',
      ),
    for (final model in s.installed)
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(model['name']),
        subtitle: Text(
          [
            fileSize(model['size']),
            if (model['id'] == s.gguf.loadedId) 'In memory',
          ].join(' · '),
        ),
        leading: const Icon(Icons.memory),
        trailing: IconButton(
          tooltip: 'Remove ${model['name']}',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => run(() async {
            if (await confirm(
                  'Remove model?',
                  'Remove ${model['name']} from this device? Existing chats will stay in your history.',
                  'Remove',
                ) &&
                mounted) {
              await s.uninstallModel(model);
            }
          }),
        ),
      ),
    if (s.gguf.loadedId != null)
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: () => run(s.unloadModel),
          child: const Text('Unload from memory'),
        ),
      ),
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.file_open_outlined),
      title: const Text('Import GGUF'),
      onTap: () => run(import),
    ),
    const Divider(height: 24),
    _heading('Hugging Face'),
    const Text(
      'Public, single-file GGUF models. Downloads count the last 30 days. Check the model card and license before downloading.',
    ),
    const SizedBox(height: 12),
    TextField(
      controller: search,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => browse(),
      decoration: InputDecoration(
        hintText: 'Search models or authors',
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          tooltip: 'Search Hugging Face',
          icon: const Icon(Icons.search),
          onPressed: () => browse(),
        ),
      ),
    ),
    _sorts(
      const {
        'downloads': 'Most downloads',
        'likes': 'Likes',
        'lastModified': 'Recently updated',
      },
      order,
      (value) {
        order = value;
        browse();
      },
    ),
  ];

  List<Widget> _repository() => [
    _heading(repository!),
    Text('License · ${license ?? 'Check the model card'}'),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        onPressed: () => launchUrl(hub('/$repository')),
        icon: const Icon(Icons.open_in_new, size: 16),
        label: const Text('View model card'),
      ),
    ),
    TextField(
      controller: filter,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        hintText: 'Filter by name or quantization',
        prefixIcon: Icon(Icons.search),
        border: OutlineInputBorder(),
      ),
    ),
    _sorts(
      const {false: 'Smallest first', true: 'Largest first'},
      largestFirst,
      (value) => setState(() => largestFirst = value),
    ),
  ];

  Widget _file(Data file) {
    final path = file['rfilename'] as String;
    final quant = quantLabel(path);
    final size = file['size'] as int;
    final job = downloads.jobs
        .where((job) => job.sha256 == file['lfs']['sha256'])
        .firstOrNull;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text([?quant, fileSize(size)].join(' · ')),
      subtitle: Text(
        [
          path,
          if (mayNotFit(size, downloads.memory))
            'May not fit in this device’s memory',
        ].join('\n'),
      ),
      trailing: job == null
          ? const Icon(Icons.download_outlined, semanticLabel: 'Download')
          : const Icon(Icons.downloading, semanticLabel: 'In downloads'),
      onTap: job == null ? () => run(() => download(file)) : null,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([s, downloads]),
    builder: (context, _) {
      final inside = repository != null;
      final term = filter.text.toLowerCase();
      final rows = inside
          ? results
                .where((r) => '${r['rfilename']}'.toLowerCase().contains(term))
                .toList()
          : results;
      final colors = Theme.of(context).colorScheme;
      final problem = error ?? s.libraryError;
      return PopScope(
        canPop: !inside,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) browse();
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Local models'),
            centerTitle: true,
            leading: inside ? BackButton(onPressed: () => browse()) : null,
          ),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: ListView(
                  key: ValueKey(repository),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 38),
                  children: [
                    if (downloads.jobs.isNotEmpty) ...[
                      _heading('Downloads'),
                      if (kIsWeb)
                        const Text(
                          'Keep this tab open. Closing or reloading it stops the download.',
                        ),
                      for (final job in downloads.jobs)
                        DownloadTile(
                          key: ValueKey(job.id),
                          job: job,
                          onCancel: () => run(() => downloads.cancel(job)),
                          onRetry: () => run(() => downloads.retry(job)),
                        ),
                    ],
                    if (problem != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                problem,
                                style: TextStyle(color: colors.error),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                s.refreshModels();
                                browse(repository);
                              },
                              child: const Text('Reload'),
                            ),
                          ],
                        ),
                      ),
                    ...inside ? _repository() : _home(),
                    const SizedBox(height: 12),
                    if (loading)
                      const LinearProgressIndicator(
                        semanticsLabel: 'Loading models',
                      )
                    else if (rows.isEmpty && error == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          inside
                              ? 'No matching single-file GGUF variants.'
                              : 'No public GGUF models found.',
                        ),
                      ),
                    if (inside)
                      for (final row in largestFirst ? rows.reversed : rows)
                        _file(row)
                    else
                      for (final row in rows)
                        _RepositoryTile(
                          key: ValueKey(row['id']),
                          model: row,
                          memory: downloads.memory,
                          detail: _detail,
                          onTap: () => browse(row['id']),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _RepositoryTile extends StatefulWidget {
  const _RepositoryTile({
    super.key,
    required this.model,
    required this.memory,
    required this.detail,
    required this.onTap,
  });
  final Data model;
  final int? memory;
  final Future<Data> Function(String repo) detail;
  final VoidCallback onTap;

  @override
  State<_RepositoryTile> createState() => _RepositoryTileState();
}

class _RepositoryTileState extends State<_RepositoryTile> {
  String _sizes = 'Checking sizes…';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String text;
    try {
      final data = await widget.detail(widget.model['id']);
      final files = installableFiles(data['siblings'] as List);
      text = data['gated'] != false && data['gated'] != null
          ? 'Needs approval on Hugging Face'
          : [
              sizeRange(files),
              if (files.isNotEmpty &&
                  mayNotFit(files.first['size'], widget.memory))
                'May not fit in this device’s memory',
            ].join('\n');
    } catch (_) {
      text = 'Open to see sizes';
    }
    if (mounted) setState(() => _sizes = text);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(widget.model['id']),
    subtitle: Text(
      '${compactCount(widget.model['downloads'] ?? 0)} downloads · ${compactCount(widget.model['likes'] ?? 0)} likes\n$_sizes',
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: widget.onTap,
  );
}

class DownloadTile extends StatelessWidget {
  const DownloadTile({
    super.key,
    required this.job,
    required this.onCancel,
    required this.onRetry,
  });
  final ModelDownload job;
  final VoidCallback onCancel, onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final failed = !job.active;
    final amount =
        '${fileSize(job.received)} of ${fileSize(job.size)} · ${(job.progress * 100).floor()}%';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(job.name, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (!failed)
            LinearProgressIndicator(
              value: job.state == DownloadState.running ? job.progress : null,
              semanticsLabel: 'Download progress',
            ),
          const SizedBox(height: 6),
          Text(
            switch (job.state) {
              DownloadState.running => amount,
              DownloadState.waiting =>
                '${job.note ?? 'Waiting to start'} · ${fileSize(job.size)}',
              DownloadState.verifying =>
                'Checking the file. This can take a few minutes.',
              DownloadState.failed => job.note ?? 'Download failed.',
            },
            style: TextStyle(
              color: failed ? colors.error : colors.onSurfaceVariant,
            ),
          ),
          Wrap(
            children: [
              if (failed && job.remote)
                TextButton(onPressed: onRetry, child: const Text('Retry')),
              TextButton(
                onPressed: onCancel,
                child: Text(failed ? 'Dismiss' : 'Cancel'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
