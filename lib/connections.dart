import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef Data = Map<String, dynamic>;
const providers = {
  'lmstudio': 'LM Studio',
  'bedrock': 'Amazon Bedrock',
  'openai': 'OpenAI',
  'anthropic': 'Anthropic',
  'gemini': 'Gemini',
};

class OakError implements Exception {
  const OakError(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

String friendly(dynamic e) {
  if (e is OakError) return e.message;
  if (e is TimeoutException) {
    return 'The provider timed out. Check the connection and try again.';
  }
  if (e is FirebaseException) {
    return 'Couldn’t sync your changes. Check your connection and account.';
  }
  return 'Couldn’t connect. Check the Oakai server and your network.';
}

Never fail(Object? code) => throw OakError(switch (code) {
  'BAD_KEY' ||
  'BEDROCK_ACCESS' ||
  'ACCESS' => 'Check the key and its permissions in Settings.',
  'LM_ACCESS' => 'LM Studio rejected the token. Check the API token and its model permissions.',
  'AUTH' => 'Sign in again to reconnect.',
  'NO_VISION' => 'This model can’t read images. Choose a model with vision, or remove the photo.',
  'BAD_IMAGE' => 'Use up to four JPEG, PNG, WebP or GIF photos per message.',
  'BEDROCK_CROSS_REGION' => 'This profile requires cross-region permission.',
  'BEDROCK_CONFIG' => 'Check your Bedrock region and API key.',
  'NO_MODELS' ||
  'MODEL_MISSING' ||
  'BEDROCK_MODEL' ||
  'BEDROCK_PROFILE' => 'Check the model ID and refresh models.',
  'TEST_BUDGET' ||
  'TEST_POLICY' => 'This request exceeds the development allowance.',
  'QUOTA' ||
  'BEDROCK_THROTTLED' => 'Your provider reached a rate or billing limit.',
  'TOO_LARGE' => 'This conversation is too long. Start a new chat.',
  'NO_CONNECTION' => 'This connection is unavailable for your account.',
  'BUSY' => 'A response is already in progress.',
  'OUTPUT_LIMIT' => 'The model used its whole reply limit before finishing. Thinking counts too. Raise Reply length for this model in AI settings.',
  'OUTPUT_FILTERED' => 'The provider declined to answer this request.',
  'STREAM_LOST' => 'The response was interrupted. Check your connection.',
  'NO_TEXT' =>
    'The model returned no text. Try a shorter prompt or another model.',
  'NO_TOOL' => "Your current chat provider doesn't support this. Only OpenAI and Gemini have image and speech APIs. Set an override in Settings > AI > Tools, or switch to a different provider.",
  'NO_IMAGE' =>
    'The image model returned no picture. Try rewording the request.',
  'IMAGE_REFUSED' =>
    'The image model declined this request. Try describing it differently.',
  'NO_AUDIO' => 'The voice model returned no audio. Try again.',
  'LM_UNAVAILABLE' =>
    'Check that LM Studio is running and reachable from this device.',
  'BAD_REQUEST' || 'BEDROCK_INPUT' => 'The model did not accept this request.',
  _ =>
    'Couldn’t finish the request. Check the provider settings and try again.',
}, code: code?.toString());

String messageWithFiles(Data message) => [
  if (message['generated'] == 'image')
    '[Oakai created an image for this request${(message['text'] as String).isEmpty ? '' : ': ${message['text']}'}]'
  else
    message['text'] as String,
  for (final f in message['files'] as List? ?? [])
    'Attached document: ${f['name']}'
        '${f['pages'] is int ? ' (PDF, ${f['pages']} pages; text only, so '
                  'images and scanned pages are not included)' : ''}'
        '\n${f['text']}',
].join('\n\n');

/// Reply lengths offered in AI settings, in tokens.
const replySizes = [1024, 2048, 4096, 8192, 16384, 32768, 65536, 128000];

/// The longest reply [model] reports it can write, or null when unknown.
int? maxReply(Data model) =>
    ((model['maxOutput'] ?? model['max_context_length']) as num?)?.toInt();

class Choice {
  const Choice(
    this.connection,
    this.model,
    this.label,
    this.provider,
    this.isLocal, {
    this.agent,
    this.vision,
  });
  final String connection, model, label, provider;
  final bool isLocal;
  final Data? agent;

  /// False when the provider reports no image input; null when unknown.
  final bool? vision;
  String get id => agent == null
      ? '$connection/$model'
      : 'agent/${agent!['id']}/$connection/$model';
  String get instructions {
    final a = agent;
    if (a == null) return '';
    return [
      a['instructions'],
      if (a['time'] == true)
        'Current local time: ${DateTime.now().toIso8601String()} ${DateTime.now().timeZoneName}',
      for (final f in a['files'] as List)
        'Reference file: ${f['name']}\n${f['text']}',
    ].join('\n\n');
  }
}

class Gateway {
  Gateway(this.user);
  final User user;
  http.Client? _active;
  void stop() {
    _active?.close();
    _active = null;
  }

  Future<http.Request> _request(String path, Data? data) async {
    final token = await user.getIdToken();
    if (token == null) fail('AUTH');
    const server = String.fromEnvironment('OAKAI_API_ORIGIN');
    // A web build without a server address uses the site that serves it.
    final origin = kIsWeb && server.isEmpty
        ? Uri.base
        : Uri.parse(
            server.isEmpty && kDebugMode ? 'http://127.0.0.1:7357' : server,
          );
    if (origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        (origin.scheme != 'https' &&
            !(origin.scheme == 'http' &&
                (kIsWeb || kDebugMode) &&
                ['127.0.0.1', 'localhost'].contains(origin.host) &&
                origin.port == 7357))) {
      throw const OakError('Configure a secure Oakai server to connect.');
    }
    final url = origin.resolve('/api/$path');
    final r = http.Request(data == null ? 'GET' : 'POST', url)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token';
    if (data != null) {
      r.headers['Content-Type'] = 'application/json';
      r.bodyBytes = utf8.encode(jsonEncode(data));
    }
    return r;
  }

  Future<Data> api(String path, [Data? data]) async {
    final client = http.Client();
    try {
      final res = await client
          .send(await _request(path, data))
          .timeout(const Duration(seconds: 40));
      final obj = jsonDecode(await res.stream.bytesToString()) as Data;
      if (res.statusCode != 200) fail(obj['error']);
      return obj;
    } finally {
      client.close();
    }
  }

  /// Image creation through the gateway; it chooses an image model from the
  /// user's connections, preferring [connectionId]. Generation can take a minute.
  Future<Data> image({
    String? connectionId,
    required String prompt,
    List<Data> images = const [],
    String shape = 'square',
    String style = 'auto',
  }) async {
    final client = http.Client();
    _active = client;
    try {
      final res = await client
          .send(
            await _request('image', {
              'connectionId': ?connectionId,
              'prompt': prompt,
              if (images.isNotEmpty) 'images': images,
              'shape': shape,
              if (style != 'auto') 'style': style,
            }),
          )
          .timeout(const Duration(seconds: 170));
      final obj = jsonDecode(await res.stream.bytesToString()) as Data;
      if (res.statusCode != 200) fail(obj['error']);
      return obj;
    } finally {
      client.close();
      if (identical(_active, client)) _active = null;
    }
  }

  /// Natural speech for [text]; returns the audio bytes and their MIME type.
  Future<({Uint8List audio, String mime, String model})> speech({
    String? connectionId,
    required String text,
    String? voice,
  }) async {
    final client = http.Client();
    try {
      final res = await client
          .send(
            await _request('speech', {
              'connectionId': ?connectionId,
              'text': text,
              'voice': ?voice,
            }),
          )
          .timeout(const Duration(seconds: 60));
      final bytes = await res.stream.toBytes();
      if (res.statusCode != 200) {
        fail((jsonDecode(utf8.decode(bytes)) as Data)['error']);
      }
      return (
        audio: bytes,
        mime: res.headers['content-type'] ?? 'audio/mpeg',
        model: res.headers['x-oakai-model'] ?? '',
      );
    } finally {
      client.close();
    }
  }

  static Uri lmOrigin(String input, {bool? phone}) {
    final raw = input.trim();
    final url = Uri.tryParse(raw.contains('://') ? raw : 'http://$raw');
    if (url == null ||
        !['http', 'https'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        url.userInfo.isNotEmpty ||
        url.port < 1 ||
        url.port > 65535 ||
        !['', '/', '/v1', '/v1/', '/api/v1', '/api/v1/'].contains(url.path)) {
      throw const OakError(
        'Enter the LM Studio server address and port without credentials.',
      );
    }
    final loopback = [
      'localhost',
      '127.0.0.1',
      '::1',
      '0.0.0.0',
    ].contains(url.host);
    if ((phone ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)) &&
        loopback) {
      throw const OakError(
        'That address points to this phone. Turn on Serve on Local Network in LM Studio and use the computer’s LAN address and port.',
      );
    }
    final parts = url.host.split('.').map(int.tryParse).toList();
    final lan =
        parts.length == 4 &&
        parts.every((n) => n != null && n >= 0 && n <= 255) &&
        (parts[0] == 10 ||
            parts[0] == 192 && parts[1] == 168 ||
            parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31);
    if (url.scheme == 'http' && !lan && !loopback) {
      throw const OakError('Use HTTPS or a private network IP address.');
    }
    return Uri.parse(url.origin);
  }

  static Never _lmFailure(int status) {
    if (status == 401 || status == 403) fail('LM_ACCESS');
    if (status == 400 || status == 422) {
      throw const OakError(
        'LM Studio rejected the request. Check the model, context length and server log.',
      );
    }
    if (status == 404) {
      throw const OakError(
        'LM Studio couldn’t find the model or API. Verify the server port and refresh models.',
      );
    }
    if (status >= 500) {
      throw OakError(
        'LM Studio returned $status. Load the model and check the server log.',
      );
    }
    throw OakError(
      'LM Studio returned HTTP $status. Check the server URL and permissions.',
    );
  }

  /// LM Studio explains rejections in the body, so show its words. Only an
  /// error about images means the model can't see.
  static Never lmRejected(int status, String body, {required bool pictures}) {
    String? detail;
    try {
      final error = (jsonDecode(body) as Map)['error'];
      final text = error is Map ? error['message'] : error;
      if (text is String && text.trim().isNotEmpty) detail = text.trim();
    } catch (_) {
      // Not JSON; fall back to the status code.
    }
    if (pictures &&
        detail != null &&
        RegExp(
          r'(does not|doesn.t|not) support.*(image|vision)|(image|vision).*(not supported|unsupported)|mmproj',
          caseSensitive: false,
          dotAll: true,
        ).hasMatch(detail)) {
      fail('NO_VISION');
    }
    if (detail == null || status == 401 || status == 403) _lmFailure(status);
    throw OakError(
      'LM Studio: ${String.fromCharCodes(detail.runes.take(300))}',
    );
  }

  static const _network = OakError(
    kIsWeb
        ? 'Cannot reach LM Studio. Check the LAN address, browser network access and CORS in LM Studio.'
        : 'Cannot reach LM Studio. Join the same Wi-Fi, check the server port and enable Serve on Local Network.',
  );

  http.Request _local(Data c, String method, String suffix) {
    final r = http.Request(method, lmOrigin(c['baseUrl']).replace(path: suffix))
      ..followRedirects = false;
    if (c['token'] != '') r.headers['Authorization'] = 'Bearer ${c['token']}';
    return r;
  }

  static List<Data> localModels(
    List<dynamic> catalog,
    Set<String> visible,
    String preferred,
  ) {
    final models = <Data>[];
    for (final m in catalog) {
      if (m['type'] != 'llm' || m['key'] is! String) continue;
      final key = m['key'] as String;
      final loaded = <String>{
        for (final instance in m['loaded_instances'] as List? ?? [])
          if (instance['id'] is String) instance['id'] as String,
      };
      // The native catalog includes downloaded files. Completions may expose
      // a custom instance name, or only the models currently in memory, so a
      // downloaded model that isn't loaded is listed from the catalog alone.
      final ids = {
        ...loaded.where(visible.contains),
        if (visible.contains(key) || loaded.isEmpty) key,
      };
      if (ids.isEmpty) continue;
      for (final id in ids) {
        final running =
            loaded.contains(id) ||
            (id == key && loaded.isNotEmpty && !loaded.any(visible.contains));
        models.add({
          'id': id,
          'name': id == key ? m['display_name'] ?? key : id,
          'available': true,
          'loaded': running,
          'enabled': preferred.isEmpty ? running : id == preferred,
          'key': key,
          if (m['capabilities']?['vision'] is bool)
            'vision': m['capabilities']['vision'],
          for (final field in const [
            'size_bytes',
            'params_string',
            'max_context_length',
            'format',
            'publisher',
          ])
            if (m[field] != null) field: m[field],
          if (m['quantization']?['name'] is String)
            'quantization': m['quantization']['name'],
        });
      }
    }
    if (preferred.isNotEmpty && !models.any((m) => m['enabled'] == true)) {
      throw const OakError(
        'That model ID isn’t available. Load it in LM Studio or clear Model ID and save again.',
      );
    }
    models.sort(
      (a, b) => a['enabled'] == b['enabled']
          ? 0
          : a['enabled'] == true
          ? -1
          : 1,
    );
    return models;
  }

  Future<Data> discoverLocal(Data c) async {
    final client = http.Client();
    try {
      Future<List> list(String path, String field) async {
        final res = await client
            .send(_local(c, 'GET', path))
            .timeout(const Duration(seconds: 12));
        if (res.statusCode != 200) _lmFailure(res.statusCode);
        final obj = jsonDecode(
          await res.stream.bytesToString().timeout(const Duration(seconds: 12)),
        );
        if (obj is! Map || obj[field] is! List) throw const FormatException();
        return obj[field] as List;
      }

      final catalog = await list('/api/v1/models', 'models');
      final visible = await list('/v1/models', 'data');
      final models = localModels(catalog, {
        for (final m in visible)
          if (m['id'] is String) m['id'] as String,
      }, c['modelId'] ?? '');
      return {...c, 'models': models};
    } on http.ClientException {
      throw _network;
    } on TimeoutException {
      throw _network;
    } on FormatException {
      throw const OakError(
        'Unexpected model list. Verify the LM Studio server address and port.',
      );
    } finally {
      client.close();
    }
  }

  /// Yields text chunks and thinking chunks from the model.
  /// Each chunk is either {'text': content} or {'thinking': content}.
  /// Pass [instructions] to include custom/project instructions; defaults to
  /// agent instructions only. [maxTokens] limits the reply, thinking included;
  /// a reply that reaches it ends with a {'limit': ...} chunk.
  Stream<Map<String, String>> generate(
    Choice choice,
    List<Data> turns,
    Data? local, {
    String? instructions,
    int? maxTokens,
  }) async* {
    var cut = false;
    final client = http.Client();
    _active = client;
    try {
      final messages = [
        for (final m in turns)
          if ((m['text'] as String).trim().isNotEmpty)
            {
              'role': m['role'],
              'content': m['text'],
              if (m['images'] != null) 'images': m['images'],
            },
      ];
      final pictures = messages.any((m) => m['images'] != null);
      final effectiveInstructions = instructions?.isNotEmpty == true
          ? instructions!
          : choice.instructions;
      late final http.Request req;
      if (local != null) {
        req = _local(local, 'POST', '/v1/chat/completions');
        req.headers['Content-Type'] = 'application/json';
        req.bodyBytes = utf8.encode(
          jsonEncode({
            'model': choice.model,
            'stream': true,
            'max_tokens': ?maxTokens,
            'messages': [
              if (effectiveInstructions.isNotEmpty)
                {'role': 'system', 'content': effectiveInstructions},
              // OpenAI-compatible content parts for pictures.
              for (final m in messages)
                m['images'] == null
                    ? m
                    : {
                        'role': m['role'],
                        'content': [
                          {'type': 'text', 'text': m['content']},
                          for (final i in m['images'] as List)
                            {
                              'type': 'image_url',
                              'image_url': {
                                'url': 'data:${i['mime']};base64,${i['data']}',
                              },
                            },
                        ],
                      },
            ],
          }),
        );
      } else {
        req = await _request('chat', {
          'connectionId': choice.connection,
          'model': choice.model,
          'messages': messages,
          'instructions': effectiveInstructions,
          'maxTokens': ?maxTokens,
        });
      }
      final res = await client.send(req).timeout(const Duration(seconds: 150));
      if (res.statusCode != 200) {
        if (local != null) {
          lmRejected(
            res.statusCode,
            await res.stream.bytesToString(),
            pictures: pictures,
          );
        }
        fail(jsonDecode(await res.stream.bytesToString())['error']);
      }
      await for (final line
          in res.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(const Duration(seconds: 150))) {
        if (line.trim().isEmpty) continue;
        if (local != null) {
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data == '[DONE]') {
            if (cut) yield {'limit': 'reached'};
            return;
          }
          final msg = jsonDecode(data);
          if (msg['error'] != null) lmRejected(200, data, pictures: pictures);
          final choices = msg['choices'] as List?;
          if (choices == null || choices.isEmpty) continue;
          if (choices.first['finish_reason'] == 'length') cut = true;
          final delta = choices.first['delta'];
          final thought = delta?['reasoning_content'] ?? delta?['reasoning'];
          if (thought is String) yield {'thinking': thought};
          final piece = delta?['content'];
          if (piece is String) yield {'text': piece};
        } else {
          final msg = jsonDecode(line);
          if (msg['error'] != null) fail(msg['error']);
          if (msg['done'] == true) {
            if (msg['limit'] == true) yield {'limit': 'reached'};
            return;
          }
          if (msg['delta'] is String) yield {'text': msg['delta'] as String};
          if (msg['thinking'] is String) yield {'thinking': msg['thinking'] as String};
        }
      }
      throw const OakError('The response was interrupted.');
    } on http.ClientException {
      if (local != null) throw _network;
      if (choice.connection == 'owner-lm') {
        throw const OakError(
          'The PC gateway disconnected. Reconnect USB forwarding or set up direct LM Studio in AI settings for a new chat.',
        );
      }
      rethrow;
    } on TimeoutException {
      if (local != null) {
        throw const OakError(
          'LM Studio timed out. Check whether the model finished loading and retry.',
        );
      }
      rethrow;
    } finally {
      client.close();
      if (identical(client, _active)) _active = null;
    }
  }
}
