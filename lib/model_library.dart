import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

String fileSize(int size) => size >= 1073741824
    ? '${(size / 1073741824).toStringAsFixed(2)} GiB'
    : '${(size / 1048576).toStringAsFixed(1)} MiB';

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
  http.Client? download;
  List<Data> results = [];
  String? repository, revision, license, error, installing;
  String order = 'downloads';
  int operation = 0;
  bool loading = false, cancelled = false;
  double progress = 0;
  Session get s => widget.session;
  @override
  void initState() {
    super.initState();
    s.refreshModels();
    browse();
  }

  @override
  void dispose() {
    cancelled = true;
    download?.close();
    catalog.close();
    search.dispose();
    filter.dispose();
    super.dispose();
  }

  Uri hub(String path, [Map<String, String>? query]) =>
      Uri.https('huggingface.co', path, query);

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
      final url = repo == null
          ? hub('/api/models', {
              'filter': 'gguf',
              'sort': order,
              'direction': '-1',
              'limit': '40',
              if (term.isNotEmpty) 'search': term,
            })
          : hub('/api/models/$repo', {'blobs': 'true'});
      final response = await catalog
          .get(url)
          .timeout(const Duration(seconds: 25));
      if (!mounted || operation != key) return;
      if (response.statusCode != 200) {
        throw const OakError(
          'Could not browse public models. Check your connection or try again later.',
        );
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (repo == null) {
        results = List<Data>.from(data)
            .where(
              (m) =>
                  m['private'] != true &&
                  (m['gated'] == false || m['gated'] == null) &&
                  RegExp(r'^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$')
                      .hasMatch(m['id'] ?? ''),
            )
            .toList();
      } else {
        revision = data['sha'];
        if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(revision ?? '')) {
          throw const OakError('Missing model revision.');
        }
        license = data['cardData']?['license']?.toString();
        results =
            List<Data>.from(data['siblings']).where((item) {
                final name = item['rfilename'] as String;
                return name.toLowerCase().endsWith('.gguf') &&
                    !name
                        .split('/')
                        .any(
                          (part) => part == '..' || part == '.' || part.isEmpty,
                        ) &&
                    !RegExp(
                      r'mmproj|-[0-9]{5}-of-[0-9]{5}\.gguf$',
                      caseSensitive: false,
                    ).hasMatch(name) &&
                    item['size'] is int &&
                    item['size'] > 24 &&
                    RegExp(r'^[0-9a-f]{64}$')
                        .hasMatch(item['lfs']?['sha256'] ?? '');
              }).toList()
              ..sort((a, b) => (a['size'] as int).compareTo(b['size'] as int));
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
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
  }

  Future<void> install({Data? remote}) async {
    if (installing != null) return;
    XFile? picked;
    late String name;
    late int size;
    Uri? url;
    if (remote != null) {
      final path = remote['rfilename'] as String;
      name = path.split('/').last;
      size = remote['size'];
      url = hub('/$repository/resolve/$revision/$path');
      final ok = await confirm(
        'Download model?',
        '$name\n${fileSize(size)} on this device\nLicense · ${license ?? 'Check the model card'}\n\nAllow at least ${fileSize(size + 512 * 1024 * 1024)} of free memory as a rough starting point. Actual use depends on the model and context. Some GGUF architectures may not run on this device.',
        'Download',
      );
      if (!ok || !mounted) return;
    } else {
      picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'GGUF',
            extensions: ['gguf'],
            mimeTypes: ['application/octet-stream', 'application/x-gguf'],
          ),
        ],
      );
      if (picked == null || !mounted) return;
      name = picked.name;
      size = await picked.length();
      if (!name.toLowerCase().endsWith('.gguf')) {
        throw const OakError('Choose a GGUF file.');
      }
      if (!mounted ||
          !await confirm(
            'Import model?',
            '$name\n${fileSize(size)}\n\nImport only files from a source you trust. A copy stays on this device.',
            'Import',
          ) ||
          !mounted) {
        return;
      }
    }
    if (installing != null) return;
    setState(() {
      installing = name;
      error = null;
      progress = 0;
      cancelled = false;
    });
    try {
      late Stream<List<int>> bytes;
      if (url != null) {
        download = http.Client();
        final res = await download!
            .send(http.Request('GET', url))
            .timeout(const Duration(seconds: 40));
        if (res.statusCode != 200) {
          throw const OakError('This file is unavailable for public download.');
        }
        bytes = res.stream.timeout(const Duration(seconds: 60));
      } else {
        bytes = picked!.openRead();
      }
      if (!mounted || cancelled) return;
      await s.installModel(
        name: name,
        size: size,
        bytes: bytes.map((part) {
          if (cancelled) throw const OakError('Cancelled.');
          return part;
        }),
        sha256: remote?['lfs']?['sha256'],
        progress: (v) {
          if (mounted) setState(() => progress = v);
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Installed. Choose this model in a new chat.'),
        ),
      );
    } catch (e) {
      if (mounted && !cancelled) {
        setState(
          () => error = e is OakError
              ? e.message
              : 'Download interrupted. Check your connection and retry.',
        );
      }
    } finally {
      download?.close();
      download = null;
      if (mounted) setState(() => installing = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final busy = installing != null;
      final inside = repository != null;
      final rows = inside
          ? results
                .where(
                  (r) => r['rfilename'].toString().toLowerCase().contains(
                    filter.text.toLowerCase(),
                  ),
                )
                .toList()
          : results;
      final colors = Theme.of(context).colorScheme;
      final used = s.installed.fold<int>(
        0,
        (sum, m) => sum + (m['size'] as int),
      );
      return Scaffold(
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
              child: Column(
                children: [
                  if (busy)
                    ListTile(
                      title: Text(
                        installing!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: LinearProgressIndicator(value: progress),
                      trailing: TextButton(
                        onPressed: () {
                          cancelled = true;
                          download?.close();
                        },
                        child: Text('Cancel · ${(progress * 100).floor()}%'),
                      ),
                    ),
                  if (error != null || s.libraryError != null)
                    ListTile(
                      title: Text(
                        error ?? s.libraryError!,
                        style: TextStyle(color: colors.error),
                      ),
                      trailing: TextButton(
                        onPressed: () {
                          s.refreshModels();
                          browse(repository);
                        },
                        child: const Text('Retry'),
                      ),
                    ),
                  Expanded(
                    child: ListView(
                      key: ValueKey(repository),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 38),
                      children: [
                        if (!inside) ...[
                          Text(
                            'On this device · ${fileSize(used)}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          for (final model in s.installed)
                            ListTile(
                              title: Text(model['name']),
                              subtitle: Text(fileSize(model['size'])),
                              leading: const Icon(Icons.memory),
                              trailing: IconButton(
                                tooltip: 'Remove model',
                                onPressed: busy
                                    ? null
                                    : () => run(() async {
                                        if (await confirm(
                                              'Remove model?',
                                              'Remove ${model['name']} from this device? Existing chats will stay in your history.',
                                              'Remove',
                                            ) &&
                                            mounted) {
                                          await s.uninstallModel(model);
                                        }
                                      }),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ),
                          if (s.gguf.loadedId != null)
                            TextButton(
                              onPressed: busy ? null : () => run(s.unloadModel),
                              child: const Text('Unload from memory'),
                            ),
                          ListTile(
                            leading: const Icon(Icons.file_open_outlined),
                            title: const Text('Import GGUF'),
                            onTap: busy ? null : () => run(() => install()),
                          ),
                          const Divider(height: 30),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Hugging Face',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              DropdownButton<String>(
                                value: order,
                                items: const [
                                  DropdownMenuItem(
                                    value: 'downloads',
                                    child: Text('Popular'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'lastModified',
                                    child: Text('Updated'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'likes',
                                    child: Text('Most liked'),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    order = v;
                                    browse();
                                  }
                                },
                              ),
                            ],
                          ),
                          const Text(
                            'Public, single-file GGUF models. Check the model card and license before downloading.',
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
                        ] else ...[
                          Text(
                            repository!,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            'License · ${license ?? 'Check the model card'}',
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () => launchUrl(hub('/$repository')),
                              icon: const Icon(Icons.open_in_new, size: 16),
                              label: const Text('View model card'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: filter,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              hintText: 'Filter files by name or quantization',
                              prefixIcon: Icon(Icons.search),
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        if (loading)
                          const LinearProgressIndicator()
                        else if (rows.isEmpty && error == null)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              inside
                                  ? 'No matching single-file GGUF variants.'
                                  : 'No public GGUF models found.',
                            ),
                          ),
                        for (final row in rows)
                          if (inside)
                            ListTile(
                              title: Text(row['rfilename']),
                              subtitle: Text(fileSize(row['size'])),
                              trailing: const Icon(Icons.download_outlined),
                              onTap: busy
                                  ? null
                                  : () => run(() => install(remote: row)),
                            )
                          else
                            ListTile(
                              title: Text(row['id']),
                              subtitle: Text(
                                '${row['downloads'] ?? 0} downloads',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => browse(row['id']),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
