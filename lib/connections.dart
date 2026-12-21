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
  const OakError(this.message);
  final String message;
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
  'LM_ACCESS' ||
  'ACCESS' => 'Check the key and its permissions in Settings.',
  'AUTH' => 'Sign in again to reconnect.',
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
  'OUTPUT_LIMIT' => 'The output limit was reached. Try a shorter request.',
  'OUTPUT_FILTERED' => 'The provider declined to answer this request.',
  'STREAM_LOST' => 'The response was interrupted. Check your connection.',
  'NO_TEXT' =>
    'The model returned no text. Try a shorter prompt or another model.',
  'LM_UNAVAILABLE' =>
    'Check that LM Studio is running and reachable from this device.',
  'BAD_REQUEST' || 'BEDROCK_INPUT' => 'The model did not accept this request.',
  _ =>
    'Couldn’t finish the request. Check the provider settings and try again.',
});

class Choice {
  const Choice(
    this.connection,
    this.model,
    this.label,
    this.provider,
    this.isLocal, {
    this.agent,
  });
  final String connection, model, label, provider;
  final bool isLocal;
  final Data? agent;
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
    final origin = kIsWeb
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

  Uri _lm(Data c, String suffix) {
    final url = Uri.tryParse((c['baseUrl'] as String).trim());
    if (url == null ||
        !['http', 'https'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        url.userInfo.isNotEmpty ||
        !['', '/', '/v1', '/v1/'].contains(url.path)) {
      throw const OakError('Enter the LM Studio address including its port.');
    }
    if (url.scheme == 'http' &&
        !RegExp(
          r'^(localhost|127\.0\.0\.1|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+)$',
        ).hasMatch(url.host)) {
      throw const OakError('Use HTTPS or a trusted private network address.');
    }
    return url.replace(path: suffix);
  }

  http.Request _local(Data c, String method, String suffix) {
    final r = http.Request(method, _lm(c, suffix))..followRedirects = false;
    if (c['token'] != '') r.headers['Authorization'] = 'Bearer ${c['token']}';
    return r;
  }

  Future<Data> discoverLocal(Data c) async {
    final client = http.Client();
    try {
      final res = await client
          .send(_local(c, 'GET', '/api/v1/models'))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        fail(res.statusCode == 401 ? 'LM_ACCESS' : 'LM_UNAVAILABLE');
      }
      final rows =
          jsonDecode(await res.stream.bytesToString())['models'] as List;
      final models = <Data>[
        for (final m in rows)
          if (m['type'] == 'llm' && m['key'] != null)
            {
              'id': m['key'],
              'name': m['display_name'] ?? m['key'],
              'available': true,
              'enabled':
                  c['modelId'] == m['key'] ||
                  (c['modelId'] == '' &&
                      (m['loaded_instances'] as List).isNotEmpty),
            },
      ];
      if (models.isEmpty ||
          (c['modelId'] != '' && !models.any((m) => m['enabled'] == true))) {
        fail('MODEL_MISSING');
      }
      if (!models.any((m) => m['enabled'] == true)) {
        models.first['enabled'] = true;
      }
      return {...c, 'models': models};
    } finally {
      client.close();
    }
  }

  Stream<String> generate(Choice choice, List<Data> turns, Data? local) async* {
    final client = http.Client();
    _active = client;
    try {
      final messages = [
        for (final m in turns)
          if ((m['text'] as String).trim().isNotEmpty)
            {'role': m['role'], 'content': m['text']},
      ];
      final instructions = choice.instructions;
      late final http.Request req;
      if (local != null) {
        req = _local(local, 'POST', '/v1/chat/completions');
        req.headers['Content-Type'] = 'application/json';
        req.bodyBytes = utf8.encode(
          jsonEncode({
            'model': choice.model,
            'stream': true,
            'messages': [
              if (instructions.isNotEmpty)
                {'role': 'system', 'content': instructions},
              ...messages,
            ],
          }),
        );
      } else {
        req = await _request('chat', {
          'connectionId': choice.connection,
          'model': choice.model,
          'messages': messages,
          'instructions': instructions,
        });
      }
      final res = await client.send(req).timeout(const Duration(seconds: 150));
      if (res.statusCode != 200) {
        if (local != null) {
          fail(res.statusCode == 401 ? 'LM_ACCESS' : 'LM_UNAVAILABLE');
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
          if (data == '[DONE]') return;
          final msg = jsonDecode(data);
          if (msg['error'] != null) fail('LM_UNAVAILABLE');
          final choices = msg['choices'] as List?;
          if (choices == null || choices.isEmpty) continue;
          final piece = choices.first['delta']?['content'];
          if (piece is String) yield piece;
        } else {
          final msg = jsonDecode(line);
          if (msg['error'] != null) fail(msg['error']);
          if (msg['done'] == true) return;
          if (msg['delta'] is String) yield msg['delta'] as String;
        }
      }
      throw const OakError('The response was interrupted.');
    } finally {
      client.close();
      if (identical(client, _active)) _active = null;
    }
  }
}
