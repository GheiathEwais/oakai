import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/ai_settings.dart';
import 'package:oakai/connections.dart';

class _User implements User {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('reply lengths read as tokens and words', () {
    expect(replyLabel(4096), '4,096 tokens, about 3,100 words');
    expect(replyLabel(128000), '128,000 tokens, about 96,000 words');
    expect(maxReply({'maxOutput': 65536}), 65536);
    expect(maxReply({'max_context_length': 4096}), 4096);
    expect(maxReply({}), isNull);
  });

  test('LM Studio gets the chosen limit and a cut-off reply is reported', () async {
    // A phone can't use a loopback address.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final bodies = <Map>[];
    server.listen((r) async {
      final body = jsonDecode(await utf8.decodeStream(r)) as Map;
      bodies.add(body);
      final reason = body['max_tokens'] == null ? 'stop' : 'length';
      r.response
        ..write('data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': 'Half'},
            },
          ],
        })}\n\n')
        ..write('data: ${jsonEncode({
          'choices': [
            {'delta': {}, 'finish_reason': reason},
          ],
        })}\n\ndata: [DONE]\n\n');
      await r.response.close();
    });
    final local = {'baseUrl': 'http://127.0.0.1:${server.port}', 'token': ''};
    Future<List<Map<String, String>>> run(int? limit) => Gateway(_User())
        .generate(
          const Choice('lm', 'm', 'M', 'LM Studio', true),
          [
            {'role': 'user', 'text': 'Hi'},
          ],
          local,
          maxTokens: limit,
        )
        .toList();
    expect(await run(2048), [
      {'text': 'Half'},
      {'limit': 'reached'},
    ]);
    expect(await run(null), [
      {'text': 'Half'},
    ]);
    expect(bodies.first['max_tokens'], 2048);
    expect(bodies.last.containsKey('max_tokens'), isFalse);
  });
}
