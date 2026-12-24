import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:crypto/crypto.dart' as crypto;

import 'chat_images.dart';
import 'connections.dart';
import 'gguf.dart';
import 'model_downloads.dart';
export 'connections.dart';

class Session extends ChangeNotifier {
  Session(this.user) : gateway = Gateway(user) {
    _init();
  }
  final User user;
  final Gateway gateway;
  late final gguf = GgufStore(user.uid);
  late final downloads = ModelDownloads(
    user.uid,
    gguf,
    onInstalled: refreshModels,
  );
  late final images = ChatImages(user.uid);

  static Iterable<String> _imageIds(Iterable<Data> chats) sync* {
    for (final c in chats) {
      for (final m in c['messages'] as List? ?? const []) {
        for (final img in m['images'] as List? ?? const []) {
          if (img['id'] is String) yield img['id'] as String;
        }
      }
    }
  }

  List<Data> installed = [];
  String? libraryError;

  Future<void> refreshModels() async {
    try {
      installed = await gguf.list();
      libraryError = null;
    } catch (e) {
      libraryError = friendly(e);
    }
    update();
  }

  Future<void> uninstallModel(Data model) async {
    await gguf.remove(model['id']);
    await refreshModels();
  }

  Future<void> unloadModel() async {
    await gguf.unload();
    update();
  }

  late final home = FirebaseFirestore.instance
      .collection('users')
      .doc(user.uid);
  static const vault = FlutterSecureStorage();
  final subscriptions = <StreamSubscription<dynamic>>[];
  List<Data> cloud = [], device = [], agents = [], localChats = [], synced = [];
  List<Data> notes = [], folders = [];
  List<Data> turns = [];
  bool libraryGridView = true;
  String? currentId, selectedId, error, gatewayError, deviceDefault;
  String? currentProjectId;
  String? _projectInstructions;
  String get effectiveDefault => deviceDefault ?? defaultId;
  Future<void> useOnDevice(String? id) async {
    if (!_vaultReady) {
      throw const OakError('Reopen Oakai to unlock device storage.');
    }
    final previous = deviceDefault;
    deviceDefault = id;
    try {
      await saveLocal();
    } catch (_) {
      deviceDefault = previous;
      rethrow;
    }
    if (turns.isEmpty) selectedId = null;
    clear();
  }

  String defaultId = '';
  Data enabled = {};
  bool loading = true, sending = false, _disposed = false, _cancelled = false;
  bool _vaultReady = false;

  /// Keeps new local-model chats out of the account's synced history.
  bool deviceOnlyChats = false;
  Future<void> setDeviceOnlyChats(bool value) async {
    final previous = deviceOnlyChats;
    deviceOnlyChats = value;
    update();
    try {
      await saveLocal();
    } catch (e) {
      deviceOnlyChats = previous;
      problem(e);
    }
  }

  /// Reply lengths chosen on this device, in tokens, by connection and model.
  Map<String, int> replyLimits = {};
  int? replyLimit(String connection, String model) =>
      replyLimits['$connection/$model'];
  Future<void> setReplyLimit(String connection, String model, int? value) async {
    final previous = replyLimits;
    replyLimits = {...previous}..remove('$connection/$model');
    if (value != null) replyLimits['$connection/$model'] = value;
    update();
    try {
      await saveLocal();
    } catch (e) {
      replyLimits = previous;
      problem(e);
    }
  }

  /// Moves every device-only chat into the synced history.
  Future<int> uploadDeviceChats() async {
    var moved = 0;
    for (final chat in List<Data>.of(localChats)) {
      await _save({...chat, 'local': false});
      await saveLocal(
        history: localChats.where((x) => x['id'] != chat['id']).toList(),
      );
      moved++;
    }
    update();
    return moved;
  }

  bool temporary = false;
  bool _branching = false;
  String? _aboutYou, _responseStyle;
  bool searchEnabled = true;
  bool canvasEnabled = true;
  bool voiceEnabled = true;
  int _warmth = 3, _enthusiasm = 3, _structure = 3, _emoji = 2;

  /// Combines custom instructions with agent and project instructions.
  /// Skipped for temporary chats to match ChatGPT behavior.
  String _fullInstructions(Choice choice) {
    if (temporary) return choice.instructions;
    final parts = <String>[];
    if (_aboutYou?.isNotEmpty == true) {
      parts.add('About the user: $_aboutYou');
    }
    if (_responseStyle?.isNotEmpty == true) {
      parts.add('Response style: $_responseStyle');
    }
    final traits = _buildTraitsInstruction();
    if (traits.isNotEmpty) {
      parts.add(traits);
    }
    if (_projectInstructions?.isNotEmpty == true) {
      parts.add('Project instructions: $_projectInstructions');
    }
    if (choice.instructions.isNotEmpty) {
      parts.add(choice.instructions);
    }
    return parts.join('\n\n');
  }

  String _buildTraitsInstruction() {
    final traits = <String>[];
    if (_warmth != 3) {
      traits.add(switch (_warmth) {
        1 => 'very formal and professional',
        2 => 'somewhat formal',
        4 => 'friendly and approachable',
        5 => 'very casual and warm',
        _ => '',
      });
    }
    if (_enthusiasm != 3) {
      traits.add(switch (_enthusiasm) {
        1 => 'reserved and understated',
        2 => 'somewhat reserved',
        4 => 'enthusiastic',
        5 => 'very enthusiastic and expressive',
        _ => '',
      });
    }
    if (_structure != 3) {
      traits.add(switch (_structure) {
        1 => 'freeform and conversational',
        2 => 'somewhat casual in structure',
        4 => 'well-organized with clear structure',
        5 => 'highly structured with bullet points and headers',
        _ => '',
      });
    }
    final emoji = switch (_emoji) {
      1 => 'Never use emojis.',
      3 => 'Use an occasional emoji where it fits.',
      4 => 'Use emojis frequently.',
      5 => 'Use lots of emojis.',
      _ => '',
    };
    return [
      if (traits.isNotEmpty) 'Communication style: be ${traits.join(', ')}.',
      if (emoji.isNotEmpty) emoji,
    ].join(' ');
  }

  String get storageKey => 'oakai-${user.uid}';
  List<Data> get connections => [...cloud, ...device];
  List<Data> get chats => [...localChats, ...synced]
    ..sort((a, b) {
      if (a['pinned'] != b['pinned']) return a['pinned'] == true ? -1 : 1;
      return (b['updated'] as int).compareTo(a['updated'] as int);
    });
  Data? get current => chats.where((c) => c['id'] == currentId).firstOrNull;
  bool get localOnly {
    final chat = current;
    return chat == null
        ? deviceOnlyChats && selected?.isLocal == true
        : chat['local'] == true;
  }

  // Old installs used a device file identifier for local model choices.
  String _route(String id) {
    for (final m in installed) {
      final legacy = 'gguf/${m['id']}';
      if (id == legacy ||
          (id.startsWith('agent/') && id.endsWith('/$legacy'))) {
        final prefix = id.substring(0, id.length - legacy.length);
        return '${prefix}gguf/${m['key']}';
      }
    }
    return id;
  }

  bool isEnabled(Data c, Data m) =>
      m['available'] == true &&
      (enabled['${c['id']}/${m['id']}'] ?? m['enabled']) == true;
  List<Choice> get models => [
    for (final m in installed)
      Choice(
        'gguf',
        m['key'],
        (m['name'] as String).replaceFirst(
          RegExp(r'\.gguf$', caseSensitive: false),
          '',
        ),
        'On this device',
        true,
        vision: false,
      ),
    for (final c in connections)
      for (final m in (c['models'] as List).cast<Data>())
        if (isEnabled(c, m))
          Choice(
            c['id'],
            m['id'],
            m['name'],
            c['name'],
            c['type'] == 'lmstudio',
            vision: m['vision'] as bool?,
          ),
  ];

  /// Models that rejected a picture although the catalog didn't rule it out.
  final _blind = <String>{};
  bool canSee(Choice c) =>
      c.vision != false && !_blind.contains('${c.connection}/${c.model}');
  List<Choice> get choices {
    final list = models;
    final added = <Choice>[];
    for (final a in agents) {
      final m = list.where((v) => v.id == _route(a['choice'])).firstOrNull;
      if (m != null) {
        added.add(
          Choice(
            m.connection,
            m.model,
            a['name'],
            m.provider,
            m.isLocal,
            agent: a,
            vision: m.vision,
          ),
        );
      }
    }
    return [...added, ...list];
  }

  Choice? get selected {
    final items = choices;
    if (selectedId != null) {
      return items.where((v) => v.id == _route(selectedId!)).firstOrNull;
    }
    if (effectiveDefault.isNotEmpty) {
      return items.where((v) => v.id == _route(effectiveDefault)).firstOrNull;
    }
    return models.firstOrNull;
  }

  void update() {
    if (!_disposed) notifyListeners();
  }

  void problem(Object e) {
    error = friendly(e);
    update();
  }

  void clear() {
    error = null;
    update();
  }

  List<Data> docs(QuerySnapshot<Map<String, dynamic>> s) => [
    for (final d in s.docs) {...d.data(), 'id': d.id},
  ];
  Future<void> _init() async {
    unawaited(refreshModels());
    unawaited(downloads.start());
    subscriptions.add(
      home.collection('agents').snapshots().listen((snap) {
        agents = docs(snap);
        update();
      }, onError: problem),
    );
    subscriptions.add(
      home.collection('chats').snapshots().listen((snap) {
        synced = docs(snap);
        if (!sending && currentId != null && current?['local'] != true) {
          if (current == null) {
            currentId = null;
            turns = [];
            selectedId = null;
          } else {
            turns = List<Data>.from(current!['messages']);
            selectedId = current!['choice'];
          }
        }
        update();
      }, onError: problem),
    );
    subscriptions.add(
      home.collection('settings').doc('ai').snapshots().listen((snap) {
        final prefs = snap.data();
        defaultId = prefs?['default'] ?? '';
        enabled = Data.from(prefs?['enabled'] ?? {});
        update();
      }, onError: problem),
    );
    subscriptions.add(
      home.collection('settings').doc('personalization').snapshots().listen((snap) {
        final prefs = snap.data();
        _aboutYou = prefs?['aboutYou'] as String?;
        _responseStyle = prefs?['responseStyle'] as String?;
        searchEnabled = prefs?['searchEnabled'] ?? true;
        canvasEnabled = prefs?['canvasEnabled'] ?? true;
        voiceEnabled = prefs?['voiceEnabled'] ?? true;
        _warmth = (prefs?['warmth'] as int?) ?? 3;
        _enthusiasm = (prefs?['enthusiasm'] as int?) ?? 3;
        _structure = (prefs?['structure'] as int?) ?? 3;
        _emoji = (prefs?['emoji'] as int?) ?? 2;
        update();
      }, onError: problem),
    );
    try {
      final saved = await vault.read(key: storageKey);
      if (saved != null) {
        final obj = jsonDecode(saved);
        device = List<Data>.from(obj['devices']);
        deviceDefault = obj['default'] as String?;
        naturalVoice = obj['naturalVoice'] == true;
        voiceName = obj['voiceName'] as String?;
        deviceVoiceName = obj['deviceVoiceName'] as String?;
        deviceVoiceLocale = obj['deviceVoiceLocale'] as String?;
        autoReadResponses = obj['autoReadResponses'] == true;
        speechSpeed = (obj['speechSpeed'] as num?)?.toDouble() ?? 1.0;
        localChats = List<Data>.from(obj['chats']);
        notes = List<Data>.from(obj['notes'] ?? []);
        folders = List<Data>.from(obj['folders'] ?? []);
        libraryGridView = obj['libraryGridView'] ?? true;
        deviceOnlyChats = obj['deviceOnlyChats'] == true;
        replyLimits = Map<String, int>.from(obj['replyLimits'] ?? {});
      }
      _vaultReady = true;
    } catch (_) {
      error = 'This device couldn’t open local storage.';
    }
    loading = false;
    update();
    try {
      await reload();
    } catch (_) {
      // A disconnected development PC must not block a direct LAN or GGUF chat.
    }
  }

  /// Tool overrides: explicit connection IDs per capability (image, speech, etc.)
  Data toolOverrides = {};

  Future<void> reload() async {
    try {
      final obj = await gateway
          .api('connections')
          .timeout(const Duration(seconds: 10));
      cloud = List<Data>.from(obj['connections']);
      toolOverrides = Data.from(obj['toolOverrides'] ?? {});
      gatewayError = null;
    } catch (e) {
      gatewayError = e is OakError ? e.message : 'PC gateway unavailable. Direct LM Studio and on-device models work independently.';
      throw OakError(gatewayError!);
    } finally {
      update();
    }
  }

  /// Sets or clears an explicit override for a tool capability.
  Future<void> setToolOverride(String kind, String? connectionId) async {
    final previous = toolOverrides[kind];
    toolOverrides = {...toolOverrides, if (connectionId != null) kind: connectionId};
    if (connectionId == null) toolOverrides.remove(kind);
    update();
    try {
      final result = await gateway.api('tool-overrides', {kind: connectionId});
      toolOverrides = Data.from(result['toolOverrides'] ?? {});
    } catch (e) {
      toolOverrides = {...toolOverrides, if (previous != null) kind: previous};
      if (previous == null) toolOverrides.remove(kind);
      rethrow;
    } finally {
      update();
    }
  }

  Future<void> saveLocal({
    List<Data>? devices,
    List<Data>? history,
    List<Data>? notesList,
    List<Data>? foldersList,
  }) async {
    if (!_vaultReady) {
      throw const OakError('Reopen Oakai to reconnect to local storage.');
    }
    final nextDevices = devices ?? device;
    final nextChats = history ?? localChats;
    final nextNotes = notesList ?? notes;
    final nextFolders = foldersList ?? folders;
    await vault.write(
      key: storageKey,
      value: jsonEncode({
        'devices': nextDevices,
        'chats': nextChats,
        'notes': nextNotes,
        'folders': nextFolders,
        'libraryGridView': libraryGridView,
        'default': deviceDefault,
        'naturalVoice': naturalVoice,
        'voiceName': ?voiceName,
        'deviceVoiceName': ?deviceVoiceName,
        'deviceVoiceLocale': ?deviceVoiceLocale,
        'autoReadResponses': autoReadResponses,
        'deviceOnlyChats': deviceOnlyChats,
        'replyLimits': replyLimits,
        'speechSpeed': speechSpeed,
      }),
    );
    device = nextDevices;
    localChats = nextChats;
    notes = nextNotes;
    folders = nextFolders;
  }

  Future<void> saveNote(Data note) async {
    final id = note['id'] as String;
    await saveLocal(notesList: [note, ...notes.where((n) => n['id'] != id)]);
  }

  Future<void> deleteNote(String id) async {
    await saveLocal(notesList: notes.where((n) => n['id'] != id).toList());
  }

  Future<void> saveFolder(Data folder) async {
    final id = folder['id'] as String;
    await saveLocal(foldersList: [folder, ...folders.where((f) => f['id'] != id)]);
  }

  Future<void> deleteFolder(String id) async {
    await saveLocal(
      foldersList: folders.where((f) => f['id'] != id).toList(),
      notesList: notes.map((n) => n['folderId'] == id ? {...n, 'folderId': null} : n).toList(),
    );
  }

  Future<void> setLibraryGridView(bool grid) async {
    libraryGridView = grid;
    update();
    await saveLocal();
  }

  Future<void> connection(Data values, {bool refresh = false}) async {
    final id = values['id'];
    final isDevice = values['type'] == 'lmstudio' && values['managed'] != true;
    Data result;
    if (isDevice) {
      final old = device.where((c) => c['id'] == id).firstOrNull;
      final uri = Gateway.lmOrigin(values['baseUrl']);
      values['baseUrl'] = uri.origin;
      if (values['token'] == '' &&
          old != null &&
          Gateway.lmOrigin(old['baseUrl'], phone: false).origin == uri.origin) {
        values['token'] = old['token'];
      }
      // A second device can reconnect an opted-in chat by configuring the
      // same named server. Keep the URL and token out of Firestore.
      final fingerprint = crypto.sha256
          .convert(
            utf8.encode(jsonEncode([user.uid, uri.origin, values['name']])),
          )
          .toString();
      final key = 'lm-$fingerprint';
      if (device.any((item) => item['id'] == key && item['id'] != id)) {
        throw const OakError(
          'This server already has a connection with that name.',
        );
      }
      result = await gateway.discoverLocal({...values, 'id': key});
      await saveLocal(devices: [...device.where((c) => c['id'] != id), result]);
    } else {
      result = await gateway.api(
        refresh ? 'refresh' : 'connect',
        refresh ? {'id': id} : values,
      );
      if (id == null) {
        cloud.add(result);
      } else {
        cloud = cloud.map((c) => c['id'] == id ? result : c).toList();
      }
    }
    error = null;
    update();
  }

  Future<void> removeConnection(Data c) async {
    if (c['managed'] == true) return;
    if (c['type'] == 'lmstudio') {
      await saveLocal(
        devices: device.where((m) => m['id'] != c['id']).toList(),
      );
    } else {
      await gateway.api('remove', {'id': c['id']});
      cloud.removeWhere((m) => m['id'] == c['id']);
    }
    update();
  }

  Future<void> preferences({
    String? defaultChoice,
    String? key,
    bool? value,
  }) async {
    final previous = defaultId;
    final old = enabled;
    if (defaultChoice != null) defaultId = defaultChoice;
    if (key != null) enabled = {...enabled, key: value};
    update();
    try {
      await home.collection('settings').doc('ai').set({
        'default': defaultId,
        'enabled': enabled,
      });
    } catch (e) {
      enabled = old;
      defaultId = previous;
      problem(e);
    }
  }

  Future<void> agent(Data data, String? id) =>
      home.collection('agents').doc(id).set(data);
  Future<void> removeAgent(String id) =>
      home.collection('agents').doc(id).delete();
  void select(String id) {
    if (sending) return;
    if (turns.isNotEmpty && id != selectedId) {
      final wasTemporary = temporary;
      final hadProject = currentProjectId != null;
      newChat(keepProject: hadProject);
      temporary = wasTemporary;
    }
    selectedId = id;
    clear();
  }

  void toggleTemporary() {
    if (sending || currentId != null || turns.isNotEmpty) return;
    temporary = !temporary;
    clear();
  }

  void newChat({bool keepProject = false}) {
    if (sending) return;
    temporary = false;
    currentId = null;
    turns = [];
    selectedId = null;
    if (!keepProject) {
      currentProjectId = null;
      _projectInstructions = null;
    }
    clear();
  }

  void open(Data chat) {
    if (sending) return;
    temporary = false;
    currentId = chat['id'];
    selectedId = chat['choice'];
    turns = List<Data>.from(chat['messages']);
    currentProjectId = chat['projectId'] as String?;
    _projectInstructions = null;
    _projectLoad = currentProjectId == null
        ? null
        : _loadProjectInstructions(currentProjectId!);
    clear();
  }

  Future<void> setProject(String? projectId) async {
    currentProjectId = projectId;
    if (projectId == null) {
      _projectInstructions = null;
    } else {
      await _loadProjectInstructions(projectId);
    }
    update();
  }

  Future<void>? _projectLoad;
  Future<void> _loadProjectInstructions(String projectId) async {
    String? text;
    try {
      final doc = await home
          .collection('projects')
          .doc(projectId)
          .get()
          .timeout(const Duration(seconds: 10));
      text = doc.data()?['instructions'] as String?;
    } catch (_) {
      // Chat still works without the project's instructions.
    }
    // Another chat may have opened while this loaded.
    if (currentProjectId == projectId) _projectInstructions = text;
  }

  Future<void> branch(int index) async {
    final source = current;
    final model = selected;
    if (_branching ||
        source == null ||
        model == null ||
        temporary ||
        sending ||
        index < 0 ||
        index >= turns.length ||
        turns[index]['role'] != 'assistant') {
      return;
    }
    _branching = true;
    final copy = <String, dynamic>{
      'id': home.collection('chats').doc().id,
      'title':
          'Branch · ${String.fromCharCodes(source['title'].toString().runes.take(60))}',
      'messages': turns.take(index + 1).toList(),
      'choice': model.id,
      'updated': DateTime.now().millisecondsSinceEpoch,
      'pinned': false, 'archived': false,
      'local': source['local'] == true,
      if (currentProjectId != null) 'projectId': currentProjectId,
    };
    try {
      await _save(copy);
      if (!_disposed && currentId == source['id'] && !sending) open(copy);
    } catch (e) {
      problem(e);
    } finally {
      _branching = false;
    }
  }

  Future<void> _save(Data c) async {
    final id = c['id'];
    final local = c['local'] == true;
    if (local) {
      await saveLocal(history: [c, ...localChats.where((x) => x['id'] != id)]);
    } else {
      final body = Data.from(c)
        ..remove('id')
        ..remove('local');
      if (utf8.encode(jsonEncode(body)).length > 830000) {
        throw const OakError('This conversation is full. Start a new chat.');
      }
      await home
          .collection('chats')
          .doc(id)
          .set(body)
          .timeout(const Duration(seconds: 18));
    }
  }

  Future<void> change(Data chat, Data? patch) async {
    if (sending) return;
    try {
      if (patch != null) {
        await _save({...chat, ...patch});
        if (chat['local'] == true && patch['local'] == false) {
          await saveLocal(
            history: localChats.where((x) => x['id'] != chat['id']).toList(),
          );
        }
      } else {
        if (currentId == chat['id']) newChat();
        if (chat['local'] == true) {
          await saveLocal(
            history: localChats.where((x) => x['id'] != chat['id']).toList(),
          );
        } else {
          await home.collection('chats').doc(chat['id']).delete();
        }
        // Branches share pictures, so only remove ones no other chat uses.
        final kept = _imageIds(chats.where((x) => x['id'] != chat['id']))
            .toSet();
        for (final id in _imageIds([chat]).toSet().difference(kept)) {
          await images.delete(id);
        }
      }
      update();
    } catch (e) {
      problem(e);
    }
  }

  /// A one-off request outside any chat, on the device or through the chosen
  /// connection, without personal or project instructions.
  Stream<String> ask(Choice model, String prompt) async* {
    if (sending) fail('BUSY');
    final turns = [
      <String, dynamic>{'role': 'user', 'text': prompt},
    ];
    if (model.connection == 'gguf') {
      final file = installed.where((m) => m['key'] == model.model).firstOrNull;
      if (file == null) {
        throw const OakError('Install the original GGUF file to use this model.');
      }
      yield* gguf.generate(file['id'], turns, '');
      return;
    }
    final local = device.where((c) => c['id'] == model.connection).firstOrNull;
    if (model.isLocal && local == null && model.connection != 'owner-lm') {
      throw const OakError('Reconnect this device to the original model.');
    }
    await for (final chunk in gateway.generate(
      model,
      turns,
      local,
      maxTokens: replyLimit(model.connection, model.model),
    )) {
      if (chunk['limit'] != null) fail('OUTPUT_LIMIT');
      if (chunk['text'] case final String text) yield text;
    }
  }

  void stop() {
    _cancelled = true;
    gateway.stop();
    gguf.stop();
  }

  Future<void> rate(int index, int value) async {
    final chat = current;
    if (sending || chat == null || temporary) return;
    final messages = List<Data>.of(turns);
    messages[index] = {
      ...messages[index],
      'rating': messages[index]['rating'] == value ? 0 : value,
    };
    await change(chat, {'messages': messages});
    if (error == null && currentId == chat['id'] && !sending) {
      turns = messages;
      update();
    }
  }

  Future<void> retry() async {
    if (sending || turns.isEmpty) return;
    final pos = turns.lastIndexWhere((m) => m['role'] == 'user');
    if (pos < 0) return;
    if (turns[pos]['tool'] == 'image') {
      final request = turns[pos];
      turns = turns.take(pos).toList();
      return createImage(
        request['text'],
        pictures: List<Data>.from(request['images'] ?? []),
      );
    }
    if (selected == null) return;
    await send(
      turns[pos]['text'],
      retryFrom: pos,
      files: List<Data>.from(turns[pos]['files'] ?? []),
      pictures: List<Data>.from(turns[pos]['images'] ?? []),
    );
  }

  bool _preparing = false;

  /// Reads replies with a provider voice instead of the device voice. Kept
  /// per device; the reply text goes to the provider that owns the voice.
  bool naturalVoice = false;
  String? voiceName;
  String? deviceVoiceName;
  String? deviceVoiceLocale;
  bool autoReadResponses = false;
  double speechSpeed = 1.0;
  Future<void> setVoice({
    bool? natural,
    String? name,
    String? deviceName,
    String? deviceLocale,
    bool? autoRead,
    double? speed,
  }) async {
    final wasNatural = naturalVoice, wasName = voiceName;
    final wasDeviceName = deviceVoiceName, wasDeviceLocale = deviceVoiceLocale;
    final wasAutoRead = autoReadResponses, wasSpeed = speechSpeed;
    naturalVoice = natural ?? naturalVoice;
    voiceName = name ?? voiceName;
    // An empty name returns to the system default voice.
    if (deviceName != null) {
      deviceVoiceName = deviceName.isEmpty ? null : deviceName;
      deviceVoiceLocale = deviceName.isEmpty ? null : deviceLocale;
    }
    autoReadResponses = autoRead ?? autoReadResponses;
    speechSpeed = speed ?? speechSpeed;
    update();
    try {
      await saveLocal();
    } catch (e) {
      naturalVoice = wasNatural;
      voiceName = wasName;
      deviceVoiceName = wasDeviceName;
      deviceVoiceLocale = wasDeviceLocale;
      autoReadResponses = wasAutoRead;
      speechSpeed = wasSpeed;
      problem(e);
    }
  }

  /// The connection and model the gateway would use for a media [kind]
  /// (image, speech, ...). Tools ONLY come from:
  /// 1. An explicit override connection (if set), or
  /// 2. The same provider type as the current chat's connection.
  /// No silent fallback to other providers.
  ({Data connection, String model})? tool(String kind) {
    // Check for explicit override first.
    final overrideId = toolOverrides[kind] as String?;
    if (overrideId != null && overrideId.isNotEmpty) {
      final override = connections.where((c) => c['id'] == overrideId).firstOrNull;
      if (override != null) {
        final model = (override['tools'] as Map?)?[kind];
        if (model is String) return (connection: override, model: model);
      }
      // Override set but connection not found or doesn't have tool - no fallback.
      return null;
    }

    // Find the preferred connection's type to restrict to same provider.
    final preferred = selected?.connection;
    final preferredConn = connections.where((c) => c['id'] == preferred).firstOrNull;
    final preferredType = preferredConn?['type'] as String?;

    // Only look at connections of the SAME type (openai/gemini only have media tools).
    // Anthropic and Bedrock don't have image/speech APIs.
    final candidates = connections.where((c) {
      final type = c['type'] as String?;
      if (type != 'openai' && type != 'gemini') return false;
      if (preferredType != null && type != preferredType) return false;
      return true;
    }).toList();
    candidates.sort((a, b) => (b['id'] == preferred ? 1 : 0) - (a['id'] == preferred ? 1 : 0));

    for (final c in candidates) {
      final model = (c['tools'] as Map?)?[kind];
      if (model is String) return (connection: c, model: model);
    }
    return null;
  }

  /// Creates an image from [text]. Attached [pictures] are edited; with none,
  /// a follow-up edits the chat's latest created image.
  Future<void> createImage(
    String text, {
    List<Data> pictures = const [],
    String shape = 'square',
    String style = 'auto',
  }) async {
    text = text.trim();
    final route = tool('image');
    if (text.isEmpty || sending || _preparing) return;
    if (route == null) {
      try {
        fail('NO_TOOL');
      } catch (e) {
        error = friendly(e);
      }
      update();
      return;
    }
    final sources = <Data>[];
    _preparing = true;
    try {
      final ids = pictures.isNotEmpty
          ? [for (final p in pictures) p['id'] as String]
          : [
              for (final m in turns.reversed)
                if (m['generated'] == 'image')
                  for (final i in m['images'] as List? ?? const [])
                    i['id'] as String,
            ].take(1).toList();
      for (final id in ids) {
        final data = await images.get(id);
        if (data == null) continue;
        sources.add({'mime': imageMime(data), 'data': base64Encode(data)});
      }
    } finally {
      _preparing = false;
    }
    final user = <String, dynamic>{
      'role': 'user',
      'text': text,
      'tool': 'image',
      if (pictures.isNotEmpty)
        'images': [
          for (final p in pictures) {'id': p['id'], 'mime': p['mime']},
        ],
    };
    final chat = <String, dynamic>{
      'id': home.collection('chats').doc().id,
      'local': localOnly,
      'pinned': false,
      'archived': false,
      'title': String.fromCharCodes(
        text.replaceAll(RegExp(r'\s+'), ' ').runes.take(62),
      ),
      ...?current,
      'choice': selected?.id ?? selectedId,
      'updated': DateTime.now().millisecondsSinceEpoch,
      if (currentProjectId != null) 'projectId': currentProjectId,
    };
    _cancelled = false;
    sending = true;
    error = null;
    currentId = temporary ? null : chat['id'];
    turns = [...turns, user];
    final reply = <String, dynamic>{
      'role': 'assistant',
      'text': '',
      'pending': 'image',
      'model': route.model,
    };
    update();
    var done = false;
    try {
      if (!temporary) await _save({...chat, 'messages': turns});
      if (_cancelled || _disposed) return;
      turns = [...turns, reply];
      update();
      final result = await gateway.image(
        connectionId: route.connection['id'],
        prompt: text,
        images: sources,
        shape: shape,
        style: style,
      );
      if (_cancelled || _disposed) return;
      final made = (result['images'] as List).cast<Data>().first;
      final bytes = base64Decode(made['data'] as String);
      final mime = imageMime(bytes);
      if (mime == null) fail('NO_IMAGE');
      final id = await images.put(bytes);
      reply
        ..remove('pending')
        ..['generated'] = 'image'
        ..['text'] = (result['text'] as String?)?.trim() ?? ''
        ..['images'] = [
          {'id': id, 'mime': mime},
        ]
        ..['model'] = result['model'] ?? route.model;
      turns = [...turns];
      done = true;
      if (!temporary) await _save({...chat, 'messages': turns});
    } catch (e) {
      if (!_cancelled) error = friendly(e);
    } finally {
      // The request stays visible so it can be retried or edited.
      if (!done) turns = [...turns]..remove(reply);
      sending = false;
      update();
    }
  }

  /// Adds base64 pictures to [context] (parallel to [turns]) and returns the
  /// total picture bytes. At most 16 pictures, newest first.
  Future<int> _attachPictures(List<Data> turns, List<Data> context) async {
    var budget = 16, bytes = 0;
    for (var i = turns.length - 1; i >= 0 && budget > 0; i--) {
      // Providers accept pictures on user turns only.
      if (turns[i]['role'] != 'user') continue;
      final found = <Data>[];
      for (final p in turns[i]['images'] as List? ?? const []) {
        if (budget == 0) break;
        final data = await images.get(p['id'] as String);
        if (data == null) continue;
        budget--;
        bytes += data.length;
        found.add({'mime': p['mime'], 'data': base64Encode(data)});
      }
      if (found.isNotEmpty) context[i]['images'] = found;
    }
    return bytes;
  }

  /// Returns false when the message was not kept, so the caller can put it
  /// back in the composer.
  Future<bool> send(
    String text, {
    int? retryFrom,
    List<Data> files = const [],
    List<Data> pictures = const [],
  }) async {
    final active = selected;
    text = text.trim();
    if (text.isEmpty || sending || _preparing || active == null) return false;
    final previous = turns;
    final next = <Data>[
      ...turns.take(retryFrom ?? turns.length),
      {
        'role': 'user',
        'text': text,
        if (files.isNotEmpty) 'files': files,
        if (pictures.isNotEmpty)
          'images': [
            for (final p in pictures) {'id': p['id'], 'mime': p['mime']},
          ],
      },
    ];
    final local = device.where((c) => c['id'] == active.connection).firstOrNull;
    final onDevice = active.connection == 'gguf';
    final file = onDevice
        ? installed.where((m) => m['key'] == active.model).firstOrNull
        : null;
    if (onDevice && file == null) {
      problem(
        const OakError('Install the original GGUF file to continue this chat.'),
      );
      return false;
    }
    if (active.isLocal &&
        !onDevice &&
        local == null &&
        active.connection != 'owner-lm') {
      problem(const OakError('Reconnect this device to the original model.'));
      return false;
    }
    if (onDevice && pictures.isNotEmpty) {
      problem(
        const OakError(
          'On-device models can’t read images. Choose a cloud or LM Studio model with vision.',
        ),
      );
      return false;
    }
    if (pictures.isNotEmpty && !canSee(active)) {
      error = '${active.label} can’t read images. Remove the photo, or choose a model with vision.';
      update();
      return false;
    }
    final context = [
      for (final m in next)
        <String, dynamic>{'role': m['role'], 'text': messageWithFiles(m)},
    ];
    // Attach picture bytes newest first up to the gateway limit; older ones
    // and pictures attached on another device are omitted from the request.
    var bytes = 0;
    void withoutPictures() {
      for (final (i, m) in next.indexed) {
        if ((m['images'] as List?)?.isNotEmpty != true) continue;
        context[i]
          ..remove('images')
          ..['text'] =
              '[A photo was attached here. You can’t view images.]\n${messageWithFiles(m)}';
      }
    }

    if (!canSee(active)) {
      withoutPictures();
    } else {
      // Reading pictures awaits; block a second send until this one starts.
      _preparing = true;
      try {
        bytes = await _attachPictures(next, context);
      } finally {
        _preparing = false;
      }
    }
    if (bytes > 9000000) {
      error = 'These pictures are too large together. Start a new chat.';
      update();
      return false;
    }
    if (next.length > 79 ||
        utf8.encode(text).length > 48000 ||
        (!onDevice &&
            local == null &&
            utf8
                    .encode(
                      jsonEncode({
                        'connectionId': active.connection,
                        'model': active.model,
                        // Text only: pictures have their own limits above.
                        'messages': [
                          for (final m in context)
                            {'role': m['role'], 'content': m['text']},
                        ],
                        'instructions': _fullInstructions(active),
                      }),
                    )
                    .length >
                319900)) {
      error = 'Start a new conversation or send a shorter message.';
      update();
      return false;
    }
    _cancelled = false;
    sending = true;
    error = null;
    final chat = <String, dynamic>{
      'id': home.collection('chats').doc().id,
      'local': localOnly,
      'pinned': false,
      'archived': false,
      'title': String.fromCharCodes(
        text.replaceAll(RegExp(r'\s+'), ' ').runes.take(62),
      ),
      ...?current,
      'choice': active.id,
      'updated': DateTime.now().millisecondsSinceEpoch,
      if (currentProjectId != null) 'projectId': currentProjectId,
    };
    currentId = temporary ? null : chat['id'];
    selectedId = active.id;
    turns = next;
    update();
    final reply = <String, dynamic>{
      'role': 'assistant',
      'model': active.label,
      'text': '',
    };
    var rejected = false;
    try {
      if (!temporary && retryFrom == null) {
        final saved = _save({...chat, 'messages': turns});
        if (active.isLocal) {
          // Local models work offline; Firestore queues the write meanwhile.
          unawaited(saved.catchError((_) {}));
        } else {
          await saved;
        }
      }
      if (_cancelled || _disposed) return true;
      turns = [...turns, reply];
      update();
      await _projectLoad;
      if (onDevice) {
        // Local GGUF models don't support thinking - yields plain strings
        await for (final delta in gguf.generate(file!['id'], context, _fullInstructions(active))) {
          if (_cancelled || _disposed) break;
          reply['text'] += delta;
          update();
        }
      } else {
        // Gateway yields {text: ...} or {thinking: ...}
        final instructions = _fullInstructions(active);
        Future<void> stream() async {
          await for (final chunk in gateway.generate(
            active,
            context,
            local,
            instructions: instructions,
            maxTokens: replyLimit(active.connection, active.model),
          )) {
            if (_cancelled || _disposed) break;
            if (chunk['limit'] != null) reply['cut'] = true;
            if (chunk['text'] != null) reply['text'] += chunk['text'];
            if (chunk['thinking'] != null) {
              reply['thinking'] = (reply['thinking'] ?? '') + chunk['thinking'];
            }
            update();
          }
        }

        try {
          await stream();
        } on OakError catch (e) {
          if (e.code != 'NO_VISION' || _cancelled) rethrow;
          _blind.add('${active.connection}/${active.model}');
          rejected = pictures.isNotEmpty;
          if (rejected || reply['text'] != '') rethrow;
          // Only an earlier photo is at fault: answer without it rather than
          // failing every later message in this chat.
          withoutPictures();
          await stream();
        }
      }
      if (reply['text'] == '' && !_cancelled) {
        fail(reply['cut'] == true ? 'OUTPUT_LIMIT' : 'NO_TEXT');
      }
    } catch (e) {
      if (!_cancelled) error = friendly(e);
    } finally {
      if (retryFrom != null &&
          (_cancelled || error != null || reply['text'] == '')) {
        turns = previous;
      } else if (rejected) {
        await _undo(chat, previous);
      } else if (reply['text'] == '') {
        turns.remove(reply);
      } else if (!_disposed && !temporary) {
        try {
          await _save({...chat, 'messages': turns});
        } on TimeoutException catch (e) {
          // Offline with a local model: the write stays queued for later.
          if (!active.isLocal) error = friendly(e);
        } catch (e) {
          if (retryFrom != null) turns = previous;
          error = friendly(e);
        }
      }
      sending = false;
      update();
    }
    return !rejected;
  }

  /// Takes back a turn the model can never accept, so it isn't stuck in the
  /// history being re-sent.
  Future<void> _undo(Data chat, List<Data> previous) async {
    turns = previous;
    if (previous.isEmpty) currentId = null;
    if (temporary) return;
    try {
      if (previous.isNotEmpty) {
        await _save({...chat, 'messages': previous});
      } else if (chat['local'] == true) {
        await saveLocal(
          history: localChats.where((x) => x['id'] != chat['id']).toList(),
        );
      } else {
        await home
            .collection('chats')
            .doc(chat['id'])
            .delete()
            .timeout(const Duration(seconds: 18));
      }
    } catch (_) {
      // The original error is more useful to show than a cleanup failure.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    downloads.dispose();
    unawaited(gguf.dispose());
    for (final s in subscriptions) {
      s.cancel();
    }
    super.dispose();
  }
}
