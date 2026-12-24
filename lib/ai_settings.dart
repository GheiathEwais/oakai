import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'document.dart';
import 'model_library.dart';
import 'voice.dart';
import 'lm_studio.dart';

/// AI setup is one hub with a page per topic, so each stays short.
enum AiArea { home, cloud, local, tools, agents }

class AiSettings extends StatefulWidget {
  const AiSettings({
    super.key,
    required this.session,
    this.area = AiArea.home,
  });
  final Session session;
  final AiArea area;

  @override
  State<AiSettings> createState() => _AiSettingsState();
}

class _AiSettingsState extends _SettingsState<AiSettings> {
  Session get controller => widget.session;

  Future<void> _add(String type) async {
    final existing = controller.connections.map((c) => c['id']).toSet();
    final saved = await _open(
      context,
      _ConnectionEditor(controller: controller, type: type),
    );
    if (!mounted || saved != true) return;
    final added = controller.connections.where(
      (c) => !existing.contains(c['id']),
    );
    if (added.length == 1) _openModels(added.single['id']);
  }

  void _openModels(String id) {
    _open(context, _ConnectionModels(controller: controller, id: id));
  }

  Future<void> _chooseDefault() async {
    final id = await _choose<String>(
      context,
      title: 'Default for new chats',
      selected: controller.effectiveDefault,
      options: _modelOptions(controller.choices),
    );
    if (!mounted || id == null || id == controller.effectiveDefault) return;
    await run(
      () => controller.deviceDefault != null
          ? controller.useOnDevice(id)
          : controller.preferences(defaultChoice: id),
    );
  }

  /// Models the gateway picks per task from each provider's live catalog.
  /// Tools use the same provider as your chat by default; tap to override.
  Widget _tools(BuildContext context) {
    // Connections that have media tools (OpenAI and Gemini only).
    final mediaConnections = controller.connections
        .where((c) => c['type'] == 'openai' || c['type'] == 'gemini')
        .toList();

    String describe(String kind) {
      final t = controller.tool(kind);
      if (t == null) return 'Not available';
      final override = controller.toolOverrides[kind] as String?;
      final base = '${t.model} \u00b7 ${t.connection["name"]}';
      final suffix = override != null ? ' (Override)' : '';
      return '$base$suffix';
    }

    Future<void> pickOverride(String kind, String title) async {
      final currentOverride = controller.toolOverrides[kind] as String?;
      final options = [
        // Not null, which is what dismissing the sheet returns.
        const _Option('', 'Use chat provider', 'Default behavior', Icons.sync_rounded),
        for (final c in mediaConnections)
          if ((c['tools'] as Map?)?[kind] is String)
            _Option(
              c['id'] as String,
              c['name'] as String,
              '${_provider(c["type"] as String)} \u00b7 ${(c["tools"] as Map)[kind]}',
              _icon(c['type'] as String),
            ),
      ];
      if (options.length < 2) return; // No connections support this tool.
      final picked = await _choose<String>(
        context,
        title: title,
        selected: currentOverride ?? '',
        options: options,
      );
      if (mounted && picked != null && picked != (currentOverride ?? '')) {
        await run(
          () => controller.setToolOverride(kind, picked.isEmpty ? null : picked),
        );
      }
    }

    final speech = controller.tool('speech');
    final voices = speech == null
        ? const <String>[]
        : speech.connection['type'] == 'gemini'
        ? const [
            'Kore',
            'Puck',
            'Charon',
            'Aoede',
            'Fenrir',
            'Leda',
            'Orus',
            'Zephyr',
          ]
        : const [
            'marin',
            'cedar',
            'alloy',
            'ash',
            'ballad',
            'coral',
            'echo',
            'sage',
            'shimmer',
            'verse',
          ];
    final voice = voices.contains(controller.voiceName)
        ? controller.voiceName!
        : voices.firstOrNull;
    return _Section(
      note: 'Tools use the same provider as your chat by default. Tap to always use a specific connection instead. Only OpenAI and Gemini have image and speech APIs; Anthropic and Bedrock are chat only.',
      children: [
        _Row(
          title: 'Create images',
          icon: Icons.brush_outlined,
          detail: describe('image'),
          trailing: mediaConnections.isNotEmpty ? const Icon(Icons.unfold_more_rounded) : null,
          onTap: mediaConnections.isEmpty ? null : () => pickOverride('image', 'Image connection'),
        ),
        _Switch(
          title: 'Natural voice for Read aloud',
          value: controller.naturalVoice && speech != null,
          onChanged: speech == null
              ? null
              : (value) => controller.setVoice(natural: value),
        ),
        if (speech != null && controller.naturalVoice) ...[
          _Row(
            title: 'Speech connection',
            icon: Icons.record_voice_over_outlined,
            detail: describe('speech'),
            trailing: const Icon(Icons.unfold_more_rounded),
            onTap: () => pickOverride('speech', 'Speech connection'),
          ),
          _Row(
            title: 'Voice',
            icon: Icons.mic_outlined,
            detail: '$voice · ${speech.model}',
            trailing: const Icon(Icons.unfold_more_rounded),
            onTap: () async {
              final picked = await showModalBottomSheet<String>(
                context: context,
                showDragHandle: true,
                builder: (ctx) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final v in voices)
                        ListTile(
                          title: Text(v),
                          trailing: v == voice
                              ? const Icon(Icons.check_rounded)
                              : null,
                          onTap: () => Navigator.pop(ctx, v),
                        ),
                    ],
                  ),
                ),
              );
              if (picked != null) await controller.setVoice(name: picked);
            },
          ),
        ],
        _Switch(
          title: 'Auto-read responses',
          detail: 'Read assistant replies aloud',
          value: controller.autoReadResponses,
          onChanged: (value) => controller.setVoice(autoRead: value),
        ),
          _Row(
            title: 'Speech speed',
            icon: Icons.speed_rounded,
            detail: '${controller.speechSpeed.toStringAsFixed(1)}x',
            trailing: const Icon(Icons.unfold_more_rounded),
            onTap: () async {
              final picked = await showModalBottomSheet<double>(
                context: context,
                showDragHandle: true,
                builder: (ctx) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final s in [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
                        ListTile(
                          title: Text('${s}x'),
                          trailing: s == controller.speechSpeed
                              ? const Icon(Icons.check_rounded)
                              : null,
                          onTap: () => Navigator.pop(ctx, s),
                        ),
                    ],
                  ),
                ),
              );
              if (picked != null) await controller.setVoice(speed: picked);
            },
          ),
        if (!controller.naturalVoice)
          _Row(
            title: 'Device voice',
            icon: Icons.record_voice_over_outlined,
            detail: controller.deviceVoiceName?.split('.').last.replaceAll('_', ' ') ?? 'System default',
            trailing: const Icon(Icons.unfold_more_rounded),
            onTap: () async {
              final deviceVoices = await VoiceController.getDeviceVoices();
              if (!context.mounted) return;
              final picked = await showModalBottomSheet<({String name, String locale})>(
                context: context,
                showDragHandle: true,
                isScrollControlled: true,
                builder: (ctx) => DraggableScrollableSheet(
                  initialChildSize: 0.6,
                  minChildSize: 0.3,
                  maxChildSize: 0.9,
                  expand: false,
                  builder: (ctx, scrollController) {
                    final grouped = <String, List<({String name, String locale, String displayName})>>{};
                    for (final v in deviceVoices) {
                      final lang = v.locale.split('-').first.split('_').first;
                      (grouped[lang] ??= []).add(v);
                    }
                    final languages = grouped.keys.toList()..sort();
                    return SafeArea(
                      child: ListView(
                        controller: scrollController,
                        children: [
                          ListTile(
                            title: const Text('System default'),
                            trailing: controller.deviceVoiceName == null
                                ? const Icon(Icons.check_rounded)
                                : null,
                            onTap: () => Navigator.pop(ctx, (name: '', locale: '')),
                          ),
                          const Divider(),
                          for (final lang in languages) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                              child: Text(
                                lang.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            for (final v in grouped[lang]!)
                              ListTile(
                                title: Text(v.displayName),
                                subtitle: Text(v.locale),
                                trailing: v.name == controller.deviceVoiceName
                                    ? const Icon(Icons.check_rounded)
                                    : null,
                                onTap: () => Navigator.pop(ctx, (name: v.name, locale: v.locale)),
                              ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              );
              if (picked != null) {
                await controller.setVoice(
                  deviceName: picked.name,
                  deviceLocale: picked.locale,
                );
              }
            },
          ),
      ],
    );
  }

  Widget _watch(List<Widget> Function(BuildContext) children, String title) =>
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) =>
            _Page(title: title, busy: busy, children: children(context)),
      );

  @override
  Widget build(BuildContext context) => switch (widget.area) {
    AiArea.home => _watch(_home, 'AI setup'),
    AiArea.cloud => _watch(_cloud, 'Cloud providers'),
    AiArea.local => _watch(_local, 'Local models'),
    AiArea.tools => _watch((c) => [_tools(c)], 'Voice and images'),
    AiArea.agents => _watch((_) => [_agents()], 'Agents'),
  };

  void _go(AiArea area) =>
      _open(context, AiSettings(session: controller, area: area));

  List<Data> _of(String type) =>
      controller.connections.where((c) => c['type'] == type).toList();

  List<Widget> _home(BuildContext context) {
    final cloud = controller.connections
        .where((c) => c['type'] != 'lmstudio')
        .length;
    final servers = _of('lmstudio').length;
    final choices = controller.choices;
    final current = choices
        .where((c) => c.id == controller.effectiveDefault)
        .firstOrNull;
    return [
      _Section(
        title: 'Default model',
        note: 'New chats start with this model. Switch any time from the top of a chat.',
        children: [
          _Row(
            title: current?.label ?? 'Choose a model',
            icon: Icons.layers_outlined,
            detail:
                current?.provider ??
                (choices.isEmpty ? 'Add a provider below first' : null),
            trailing: const Icon(Icons.unfold_more_rounded),
            onTap: choices.isEmpty ? null : _chooseDefault,
          ),
          if (controller.deviceDefault != null)
            _Row(
              title: 'Use my account default instead',
              detail: 'This device has its own default',
              icon: Icons.devices_outlined,
              onTap: () => run(() => controller.useOnDevice(null)),
            ),
        ],
      ),
      _Section(
        title: 'Model providers',
        children: [
          _Row(
            title: 'Cloud providers',
            detail: cloud == 0
                ? 'OpenAI, Anthropic, Gemini, Amazon Bedrock'
                : '$cloud connected',
            icon: Icons.cloud_outlined,
            onTap: () => _go(AiArea.cloud),
          ),
          _Row(
            title: 'Local models',
            detail: servers == 0 && controller.installed.isEmpty
                ? 'LM Studio and Hugging Face'
                : [
                    if (servers > 0) 'LM Studio connected',
                    if (controller.installed.isNotEmpty)
                      '${controller.installed.length} on this device',
                  ].join(' · '),
            icon: Icons.memory_rounded,
            onTap: () => _go(AiArea.local),
          ),
        ],
      ),
      _Section(
        title: 'Features',
        children: [
          _Row(
            title: 'Voice and images',
            detail: 'Voices, speed, read aloud, image creation',
            icon: Icons.graphic_eq_rounded,
            onTap: () => _go(AiArea.tools),
          ),
          _Row(
            title: 'Agents',
            detail: controller.agents.isEmpty
                ? 'Reusable instructions and files'
                : '${controller.agents.length} saved',
            icon: Icons.smart_toy_outlined,
            onTap: () => _go(AiArea.agents),
          ),
        ],
      ),
    ];
  }

  Widget _connected(String type) {
    final list = _of(type);
    return _Section(
      title: _provider(type),
      children: [
        for (final c in list)
          _Row(
            title: c['name'],
            detail: [
              '${(c['models'] as List).cast<Data>().where((m) => controller.isEnabled(c, m)).length} models in chat',
              if (type == 'bedrock' && c['region'] != null) c['region'],
              if (c['managed'] == true) 'Via PC gateway',
            ].join(' · '),
            icon: Icons.check_circle_outline_rounded,
            onTap: () => _openModels(c['id']),
          ),
        _Row(
          title: list.isEmpty
              ? 'Connect ${_provider(type)}'
              : 'Add another account',
          detail: list.isEmpty
              ? type == 'bedrock'
                    ? 'Models from many companies through AWS'
                    : 'Uses your API key'
              : null,
          icon: Icons.add_rounded,
          onTap: () => _add(type),
        ),
      ],
    );
  }

  List<Widget> _cloud(BuildContext context) => [
    for (final type in const ['bedrock', 'openai', 'anthropic', 'gemini'])
      _connected(type),
    _Section(
      note: controller.gatewayError ?? 'Connections sync across your devices.',
      children: [
        _Row(
          title: controller.gatewayError == null
              ? 'Sync connections'
              : 'Reconnect to the Oakai server',
          icon: Icons.refresh_rounded,
          onTap: () => run(controller.reload, success: 'Connections synced.'),
        ),
      ],
    ),
  ];

  List<Widget> _local(BuildContext context) {
    final waiting = controller.localChats.length;
    return [
      _connected('lmstudio'),
      _Section(
        title: 'Hugging Face',
        note: 'Download a GGUF model and run it on this device without a server.',
        children: [
          _Row(
            title: 'Browse and download models',
            detail: controller.installed.isEmpty
                ? 'None installed'
                : '${controller.installed.length} installed',
            icon: Icons.download_outlined,
            onTap: () => _open(context, ModelLibrary(session: controller)),
          ),
        ],
      ),
      _Section(
        title: 'Chat history',
        note: 'Local-model chats save to your account like other chats. The model still runs locally. Photos stay on this device.',
        children: [
          _Switch(
            title: 'Keep new local chats on this device only',
            value: controller.deviceOnlyChats,
            onChanged: controller.setDeviceOnlyChats,
          ),
          if (waiting > 0)
            _Row(
              title: 'Save $waiting device-only ${waiting == 1 ? 'chat' : 'chats'} to my account',
              icon: Icons.cloud_upload_outlined,
              onTap: () => run(
                () async => controller.uploadDeviceChats(),
                success: 'Chats saved to your account.',
              ),
            ),
        ],
      ),
    ];
  }

  Widget _agents() {
    final canCreate = controller.models.isNotEmpty;
    return _Section(
      note: canCreate
          ? 'Give an agent a model, instructions and reference files for a recurring task.'
          : 'Connect a provider and enable a model to create an agent.',
      children: [
        for (final agent in controller.agents)
          _Row(
            title: agent['name'],
            icon: Icons.smart_toy_outlined,
            detail:
                controller.models
                    .where((m) => m.id == agent['choice'])
                    .firstOrNull
                    ?.label ??
                'Choose an available model',
            onTap: () => _open(
              context,
              _AgentEditor(controller: controller, agent: agent),
            ),
          ),
        _Row(
          title: 'Create agent',
          icon: Icons.add_rounded,
          onTap: canCreate
              ? () => _open(context, _AgentEditor(controller: controller))
              : null,
        ),
      ],
    );
  }
}

String _provider(String type) => providers[type] ?? type;
IconData _icon(String type) =>
    type == 'lmstudio' ? Icons.desktop_windows_outlined : Icons.cloud_outlined;

class _ConnectionEditor extends StatefulWidget {
  const _ConnectionEditor({
    required this.controller,
    required this.type,
    this.connection,
  });

  final Session controller;
  final String type;
  final Data? connection;

  @override
  State<_ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEditorState extends _SettingsState<_ConnectionEditor> {
  late final _name = TextEditingController(
    text:
        widget.connection?['name'] ??
        (widget.type == 'lmstudio' ? 'LM Studio' : ''),
  );
  late final _url = TextEditingController(text: widget.connection?['baseUrl']);
  late final _region = TextEditingController(
    text: widget.connection?['region'],
  );
  late final _model = TextEditingController(
    text: widget.connection?['modelId'],
  );
  final _token = TextEditingController();
  late bool _cross = widget.connection?['allowCrossRegion'] ?? false;
  bool get _bedrock => widget.type == 'bedrock';
  bool get _local => widget.type == 'lmstudio';

  @override
  void dispose() {
    for (final field in [_name, _url, _region, _model, _token]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      return _notice(context, 'Enter a connection name.');
    }
    if (_local) {
      try {
        Gateway.lmOrigin(_url.text);
      } on OakError catch (e) {
        return _notice(context, e.message);
      }
    } else {
      if (_bedrock && _region.text.trim().isEmpty) {
        return _notice(context, 'Enter your AWS Region.');
      }
      if (widget.connection == null && _token.text.trim().isEmpty) {
        return _notice(context, 'Enter an API key.');
      }
    }
    await run(
      () => widget.controller.connection({
        if (widget.connection != null) 'id': widget.connection!['id'],
        'name': _name.text.trim(),
        'type': widget.type,
        'token': _token.text.trim(),
        'baseUrl': _url.text.trim(),
        'region': _region.text.trim().toLowerCase(),
        'modelId': _model.text.trim(),
        'allowCrossRegion': _cross,
      }),
      close: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.connection != null;
    return _Page(
      title: _provider(widget.type),
      busy: busy,
      save: _save,
      children: [
        _Field(
          label: 'Connection name',
          hint: _local ? 'Home computer' : 'Work account',
          controller: _name,
        ),
        if (_bedrock)
          _Field(
            label: 'AWS Region',
            hint: 'us-east-1',
            controller: _region,
            note: 'Use the region where you configured Bedrock.',
          )
        else if (_local)
          _Field(
            label: 'Server URL',
            hint: 'http://192.168.1.10:1234',
            controller: _url,
            keyboard: TextInputType.url,
            note: 'Join the same network. In LM Studio, turn on Serve on Local Network and enter the displayed IP and port. Use HTTP only on trusted networks because it is unencrypted.',
          ),
        _Field(
          label: _local ? 'API token' : 'API key',
          hint: editing
              ? 'Leave blank to keep your key'
              : (_local ? 'Optional' : 'Paste your API key'),
          secret: true,
          controller: _token,
          note: _local
              ? 'This connection stays on this device. Oakai contacts the server directly. ${editing ? "Re-enter your token if you change the URL." : ""}'
              : "Oakai's server sends requests to this provider. The connection syncs across your devices. ${editing && _bedrock ? 'Re-enter your key if you change regions.' : ''}",
        ),
        if (_bedrock)
          _Section(
            note: 'Cross-region profiles can send your prompts and files to another AWS Region.',
            children: [
              _Switch(
                title: 'Allow cross-region inference',
                value: _cross,
                onChanged: (value) => setState(() => _cross = value),
              ),
            ],
          ),
        _Field(
          label: _bedrock ? 'Model or inference profile ID' : 'Model ID',
          hint: 'Optional',
          controller: _model,
          note: 'Oakai refreshes the model list when you save. Enter an ID to include a specific model.',
        ),
      ],
    );
  }
}

class _ConnectionModels extends StatefulWidget {
  const _ConnectionModels({required this.controller, required this.id});
  final Session controller;
  final String id;

  @override
  State<_ConnectionModels> createState() => _ConnectionModelsState();
}

class _ConnectionModelsState extends _SettingsState<_ConnectionModels> {
  String _query = '';

  Future<void> _remove(Data connection) async {
    final affected = widget.controller.agents
        .where((a) => a['choice'].toString().startsWith("${connection['id']}/"))
        .map((a) => a['name'])
        .join(', ');
    if (await _confirm(
          context,
          'Remove connection?',
          'Remove "${connection['name']}" and its models from Oakai?'
              '${affected.isEmpty ? '' : '\n\nThese agents will need another model to work again.\n$affected'}',
          'Remove',
        ) &&
        mounted) {
      await run(
        () => widget.controller.removeConnection(connection),
        close: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final connection = controller.connections
          .where((c) => c['id'] == widget.id)
          .firstOrNull;
      if (connection == null) {
        return _Page(
          title: 'Models',
          busy: busy,
          children: const [_Help('This connection has been removed.')],
        );
      }
      final models = (connection['models'] as List).cast<Data>().where(
        (m) => _matches(_query, m['name'], m['id']),
      );
      final enabled = (connection['models'] as List)
          .cast<Data>()
          .where((m) => controller.isEnabled(connection, m))
          .length;
      return _Page(
        title: connection['name'],
        busy: busy,
        children: [
          _Section(
            title: 'Connection',
            children: [
              _Row(
                title: _provider(connection['type']),
                icon: _icon(connection['type']),
                detail: [
                  if (connection['type'] == 'bedrock') connection['region'],
                  if (connection['type'] == 'lmstudio' &&
                      connection['baseUrl'] != null)
                    connection['baseUrl'],
                  if (connection['managed'] != true) 'Edit connection',
                  if (connection['managed'] == true) 'Via PC gateway',
                ].join(' · '),
                trailing: connection['managed'] == true
                    ? null
                    : const Icon(
                        Icons.edit_outlined,
                        semanticLabel: 'Edit connection',
                        size: 20,
                      ),
                onTap: connection['managed'] == true
                    ? null
                    : () => _open(
                        context,
                        _ConnectionEditor(
                          controller: controller,
                          type: connection['type'],
                          connection: connection,
                        ),
                      ),
              ),
              if (connection['type'] == 'lmstudio' && connection['managed'] != true)
                _Row(
                  title: 'Manage and download models',
                  detail: 'Load, unload, search and download',
                  icon: Icons.download_rounded,
                  onTap: () => _open(
                    context,
                    LmStudioPage(session: controller, connectionId: widget.id),
                  ),
                ),
              _Row(
                title: 'Refresh models',
                icon: Icons.refresh_rounded,
                onTap: () => run(
                  () => controller.connection({...connection}, refresh: true),
                  success: 'Model list refreshed.',
                ),
              ),
            ],
          ),
          if (connection['type'] == 'lmstudio' && connection['managed'] != true)
            _Section(
              title: 'Direct connection',
              note: enabled == 0
                  ? 'Load a model in LM Studio and refresh, or enable an available model below.'
                  : 'New chats on this device can use this connection without the PC gateway. Existing conversations keep their original model.',
              children: [
                for (final m in controller.models.where(
                  (m) => m.connection == widget.id,
                ))
                  _Row(
                    title: controller.deviceDefault == m.id
                        ? 'Using ${m.label} on this device'
                        : 'Use ${m.label} on this device',
                    detail: 'For new chats',
                    icon: controller.deviceDefault == m.id
                        ? Icons.check_circle_outline
                        : Icons.chat_bubble_outline,
                    onTap: () => run(() async {
                      await controller.useOnDevice(m.id);
                      if (context.mounted) {
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      }
                    }),
                  ),
                if (enabled == 0) const _Help('No enabled models.'),
              ],
            ),
          if ((connection['models'] as List).cast<Data>().length > 6 ||
              _query.isNotEmpty)
            _Search(onChanged: (value) => setState(() => _query = value)),
          _Section(
            title: 'Models · $enabled enabled',
            children: [
              if (models.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    _query.isNotEmpty ? 'No matching models.' : 'No models found. Refresh the list or check the connection settings.',
                  ),
                ),
              for (final model in models) _modelRow(connection, model),
            ],
          ),
          if (enabled > 0)
            _Section(
              title: 'Reply length',
              note:
                  'The most a model can write in one reply, including its thinking. Longer replies can cost more. Saved on this device.',
              children: [
                for (final model in models)
                  if (controller.isEnabled(connection, model))
                    _replyRow(connection, model),
              ],
            ),
          if (connection['managed'] != true)
            _Section(
              children: [
                _Row(
                  title: 'Remove connection',
                  destructive: true,
                  icon: Icons.delete_outline_rounded,
                  onTap: () => _remove(connection),
                ),
              ],
            ),
        ],
      );
    },
  );

  Widget _replyRow(Data connection, Data model) {
    final controller = widget.controller;
    // LM Studio applies its own limit when Oakai connects to it directly.
    final direct =
        connection['type'] == 'lmstudio' && connection['managed'] != true;
    final standard = direct ? 'No limit' : '${replyLabel(4096)} (default)';
    final chosen = controller.replyLimit(connection['id'], model['id']);
    final most = maxReply(model);
    final sizes = {
      for (final n in replySizes)
        if ((most == null || n <= most) && (direct || n != 4096)) n,
      if (!direct && most != null && most > 4096 && most <= 128000) most,
    }.toList()..sort();
    return _Row(
      title: model['name'].isEmpty ? model['id'] : model['name'],
      detail: chosen == null ? standard : replyLabel(chosen),
      icon: Icons.short_text_rounded,
      trailing: const Icon(Icons.unfold_more_rounded),
      onTap: () async {
        final picked = await _choose<int>(
          context,
          title: 'Reply length',
          selected: chosen ?? 0,
          searchable: false,
          options: [
            _Option(0, standard, null, Icons.restart_alt_rounded),
            for (final n in sizes)
              _Option(
                n,
                replyLabel(n),
                n == most ? 'The most this model can write' : null,
                Icons.short_text_rounded,
              ),
          ],
        );
        if (picked == null) return;
        await controller.setReplyLimit(
          connection['id'],
          model['id'],
          picked == 0 ? null : picked,
        );
      },
    );
  }

  Widget _modelRow(Data connection, Data model) {
    final blocked =
        model['crossRegion'] == true && connection['allowCrossRegion'] != true;
    final detail = [
      if (model['name'].isNotEmpty && model['name'] != model['id']) model['id'],
      if (blocked)
        'Requires cross-region inference'
      else if (model['crossRegion'] == true)
        'Cross-region',
      if (model['available'] != true) 'Unavailable',
      if (model['loaded'] == true) 'Loaded',
      if (model['loaded'] == false) 'May need to load',
    ].join(' · ');
    return _Switch(
      title: model['name'].isEmpty ? model['id'] : model['name'],
      detail: detail.isEmpty ? null : detail,
      value: widget.controller.isEnabled(connection, model),
      onChanged:
          widget.controller.isEnabled(connection, model) ||
              (model['available'] == true && !blocked)
          ? (value) => run(
              () => widget.controller.preferences(
                key: '${connection["id"]}/${model["id"]}',
                value: value,
              ),
            )
          : null,
    );
  }
}

/// 4096 tokens as "4,096 tokens, about 3,000 words".
String replyLabel(int tokens) {
  String group(int n) => n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => ',',
  );
  return '${group(tokens)} tokens, about ${group((tokens * .75 / 100).round() * 100)} words';
}

Future<bool?> _open(BuildContext context, Widget screen) =>
    Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => screen));

void _notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
  String action,
) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

abstract class _SettingsState<T extends StatefulWidget> extends State<T> {
  bool busy = false;

  Future<void> run(
    Future<void> Function() operation, {
    bool close = false,
    String? success,
  }) async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    try {
      await operation();
      if (!mounted) return;
      if (success != null) _notice(context, success);
      if (close) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        _notice(
          context,
          error is FormatException ? error.message : friendly(error),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.busy,
    required this.children,
    this.save,
  });
  final String title;
  final bool busy;
  final List<Widget> children;
  final VoidCallback? save;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: colors.brightness == Brightness.light
            ? const Color(0xfff2f2f7)
            : Colors.black,
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 76,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton.filled(
                              style: IconButton.styleFrom(
                                backgroundColor: colors.surfaceContainerLowest,
                                foregroundColor: colors.onSurface,
                              ),
                              tooltip: 'Back',
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                size: 20,
                              ),
                              onPressed: busy
                                  ? null
                                  : () => Navigator.maybePop(context),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 76,
                          child: save == null
                              ? null
                              : TextButton(
                                  style: TextButton.styleFrom(
                                    backgroundColor:
                                        colors.surfaceContainerLowest,
                                    foregroundColor: colors.onSurface,
                                  ),
                                  onPressed: busy ? null : save,
                                  child: const Text(
                                    'Save',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 3,
                    child: busy
                        ? const LinearProgressIndicator(
                            semanticsLabel: 'Updating settings',
                          )
                        : null,
                  ),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: busy,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        children: children,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({this.title, required this.children, this.note});
  final String? title;
  final List<Widget> children;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 9),
              child: Semantics(
                container: true,
                header: true,
                child: Text(
                  title!,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          Material(
            color: colors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: child is _Row && child.icon != null ? 52 : 16,
                      endIndent: 16,
                    ),
                  child,
                ],
              ],
            ),
          ),
          if (note != null) _Help(note!),
        ],
      ),
    );
  }
}

class _Help extends StatelessWidget {
  const _Help(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 1.35,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.hint,
    required this.controller,
    this.note,
    this.keyboard,
    this.secret = false,
    this.long = false,
  });
  final String label;
  final String hint;
  final TextEditingController controller;
  final String? note;
  final TextInputType? keyboard;
  final bool secret;
  final bool long;

  @override
  Widget build(BuildContext context) => _Section(
    title: label,
    note: note,
    children: [
      Semantics(
        label: label,
        child: TextField(
          controller: controller,
          keyboardType:
              keyboard ?? (long ? TextInputType.multiline : TextInputType.text),
          textInputAction: long
              ? TextInputAction.newline
              : TextInputAction.done,
          minLines: long ? 4 : 1,
          maxLines: long ? 10 : 1,
          obscureText: secret,
          enableIMEPersonalizedLearning: !secret,
          autofillHints: null,
          enableSuggestions: long,
          autocorrect: long,
          decoration: InputDecoration(
            border: InputBorder.none,
            hintText: hint,
            hintMaxLines: long ? 4 : 1,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 16,
            ),
          ),
        ),
      ),
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.detail,
    this.icon,
    this.trailing,
    this.destructive = false,
    this.onTap,
  });
  final String title;
  final String? detail;
  final IconData? icon;
  final Widget? trailing;
  final bool destructive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = destructive ? colors.error : colors.onSurface;
    return ListTile(
      onTap: onTap,
      leading: icon == null ? null : Icon(icon, size: 22, color: ink),
      contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 2),
      horizontalTitleGap: 12,
      minLeadingWidth: 22,
      title: Text(title, style: TextStyle(color: ink, fontSize: 16)),
      subtitle: detail == null
          ? null
          : Text(detail!, style: TextStyle(color: colors.onSurfaceVariant)),
      trailing:
          trailing ??
          (onTap != null && !destructive && icon != Icons.refresh_rounded
              ? Icon(Icons.chevron_right_rounded, color: colors.outline)
              : null),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.title,
    this.detail,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile.adaptive(
    value: value,
    onChanged: onChanged,
    activeTrackColor: const Color(0xff34b759),
    activeThumbColor: Colors.white,
    title: Text(title),
    subtitle: detail == null ? null : Text(detail!),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
  );
}

class _Search extends StatelessWidget {
  const _Search({required this.onChanged});
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: TextField(
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: 'Search models',
        prefixIcon: const Icon(Icons.search_rounded, size: 22),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(30),
          borderSide: BorderSide.none,
        ),
      ),
    ),
  );
}

bool _matches(String query, String title, String? detail) =>
    '$title ${detail ?? ''}'.toLowerCase().contains(query.trim().toLowerCase());

class _Option<T> {
  const _Option(this.id, this.title, this.detail, this.icon);
  final T id;
  final String title;
  final String? detail;
  final IconData icon;
}

List<_Option<String>> _modelOptions(Iterable<Choice> choices) => [
  for (final choice in choices)
    _Option(
      choice.id,
      choice.label,
      choice.provider,
      choice.agent != null
          ? Icons.auto_awesome_outlined
          : Icons.layers_outlined,
    ),
];

Future<T?> _choose<T>(
  BuildContext context, {
  required String title,
  required List<_Option<T>> options,
  T? selected,
  bool searchable = true,
}) {
  var query = '';
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final matches = options
            .where((o) => _matches(query, o.title, o.detail))
            .toList();
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (searchable && options.length > 6)
                    _Search(onChanged: (value) => update(() => query = value)),
                  _Section(
                    children: [
                      if (matches.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('No matching models.'),
                        ),
                      for (final item in matches)
                        _Row(
                          title: item.title,
                          detail: item.detail,
                          icon: item.icon,
                          trailing: item.id == selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  semanticLabel: 'Selected',
                                )
                              : const SizedBox.shrink(),
                          onTap: () => Navigator.pop(context, item.id),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _AgentEditor extends StatefulWidget {
  const _AgentEditor({required this.controller, this.agent});
  final Session controller;
  final Data? agent;

  @override
  State<_AgentEditor> createState() => _AgentEditorState();
}

class _AgentEditorState extends _SettingsState<_AgentEditor> {
  late final _name = TextEditingController(text: widget.agent?['name']);
  late final _instructions = TextEditingController(
    text: widget.agent?['instructions'],
  );
  late final _files = List<Data>.from(widget.agent?['files'] ?? []);
  late bool _time = widget.agent?['time'] == true;
  late String? _choice =
      widget.agent?['choice'] ??
      widget.controller.models
          .where((c) => c.id == widget.controller.defaultId)
          .firstOrNull
          ?.id;

  @override
  void dispose() {
    _name.dispose();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _chooseModel() async {
    final choice = await _choose<String>(
      context,
      title: 'Agent model',
      selected: _choice,
      options: _modelOptions(widget.controller.models),
    );
    if (mounted && choice != null) setState(() => _choice = choice);
  }

  Future<void> _filesFromDevice() async {
    final picked = await Document.references(
      const XTypeGroup(
        label: 'Text and Markdown',
        extensions: ['txt', 'md', 'markdown'],
        mimeTypes: ['text/plain', 'text/markdown', 'text/x-markdown'],
        uniformTypeIdentifiers: [
          'public.plain-text',
          'net.daringfireball.markdown',
        ],
      ),
    );
    if (_files.length + picked.length > 3) {
      throw const FormatException('Choose up to 3 files in total.');
    }
    final next = [..._files];
    var remaining = 24 * 1024;
    for (final file in next) {
      remaining -= utf8.encode(file['text']).length;
    }
    for (final file in picked) {
      if (!RegExp(
            r'\.(txt|md|markdown)$',
            caseSensitive: false,
          ).hasMatch(file.name) ||
          file.name.length > 150) {
        throw const FormatException(
          'Choose a text or Markdown file with a short filename.',
        );
      }
      if (next.any((f) => f['name'] == file.name)) {
        throw const FormatException(
          'A file with that name is already attached.',
        );
      }
      if (file.size > remaining) {
        throw const FormatException('Keep the total file size under 24 KB.');
      }
      final bytes = await file.readTextFile(remaining);
      remaining -= bytes.length;
      if (remaining < 0) {
        throw const FormatException('Keep the total file size under 24 KB.');
      }
      String text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        throw const FormatException('Choose a UTF-8 text or Markdown file.');
      }
      if (text.trim().isEmpty || text.contains('\x00')) {
        throw const FormatException('Choose a file containing plain text.');
      }
      next.add({'name': file.name, 'text': text});
    }
    if (mounted) {
      setState(
        () => _files
          ..clear()
          ..addAll(next),
      );
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final instructions = _instructions.text.trim();
    if (name.isEmpty || name.length > 80) {
      return _notice(context, 'Enter an agent name of up to 80 characters.');
    }
    if (instructions.isEmpty || instructions.length > 8000) {
      return _notice(context, 'Enter instructions of up to 8,000 characters.');
    }
    if (!widget.controller.models.any((c) => c.id == _choice)) {
      return _notice(context, 'Choose an enabled model.');
    }
    await run(
      () => widget.controller.agent({
        'name': name,
        'instructions': instructions,
        'choice': _choice,
        'files': _files,
        'time': _time,
      }, widget.agent?['id']),
      close: true,
    );
  }

  Future<void> _delete() async {
    if (await _confirm(
          context,
          'Delete agent?',
          'Delete this agent and its reference files from Oakai?',
          'Delete',
        ) &&
        mounted) {
      await run(
        () => widget.controller.removeAgent(widget.agent!['id']),
        close: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final model = widget.controller.models
          .where((c) => c.id == _choice)
          .firstOrNull;
      return _Page(
        title: widget.agent == null ? 'New agent' : 'Edit agent',
        busy: busy,
        save: _save,
        children: [
          _Field(label: 'Name', hint: 'Writing coach', controller: _name),
          _Section(
            title: 'Model',
            children: [
              _Row(
                title:
                    model?.label ??
                    (widget.controller.models.isEmpty
                        ? 'Enable a model in AI settings'
                        : 'Choose a model'),
                detail: model?.provider,
                trailing: const Icon(Icons.unfold_more_rounded),
                onTap: widget.controller.models.isEmpty ? null : _chooseModel,
              ),
            ],
          ),
          _Field(
            label: 'Instructions',
            hint: 'How should this agent help you?',
            controller: _instructions,
            long: true,
          ),
          _Section(
            title: 'Tools',
            note: 'Include the current date and time from this device with each message.',
            children: [
              _Switch(
                title: 'Local date and time',
                value: _time,
                onChanged: (value) => setState(() => _time = value),
              ),
            ],
          ),
          _Section(
            title: 'Reference files',
            note: 'Up to 3 text or Markdown files, 24 KB total. Agent instructions and files sync to your account and go to the selected model with each message.',
            children: [
              for (final file in _files)
                _Row(
                  title: file['name'],
                  icon: Icons.description_outlined,
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(file['name']),
                      scrollable: true,
                      content: SelectableText(file['text']),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove ${file["name"]}',
                    onPressed: () => setState(() => _files.remove(file)),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              if (_files.length < 3)
                _Row(
                  title: 'Add files',
                  icon: Icons.add_rounded,
                  onTap: () => run(_filesFromDevice),
                ),
            ],
          ),
          if (widget.agent != null)
            _Section(
              children: [
                _Row(
                  title: 'Delete agent',
                  icon: Icons.delete_outline_rounded,
                  destructive: true,
                  onTap: _delete,
                ),
              ],
            ),
        ],
      );
    },
  );
}
