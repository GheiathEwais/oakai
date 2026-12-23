import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oakai/connections.dart';
import 'package:oakai/lm_studio.dart';

const _connection = {'baseUrl': 'http://192.168.1.10:1234', 'token': 'secret'};

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

const _installed = {
  'models': [
    {
      'type': 'llm',
      'key': 'qwen/qwen3-4b',
      'display_name': 'Qwen3 4B',
      'size_bytes': 2279145003,
      'params_string': '4B',
      'max_context_length': 40960,
      'format': 'gguf',
      'quantization': {'name': 'Q4_K_M'},
      'capabilities': {'vision': true, 'trained_for_tool_use': true},
      'loaded_instances': [],
    },
    {
      'type': 'llm',
      'key': 'big',
      'display_name': 'Another big model',
      'size_bytes': 65000000000,
      'format': 'gguf',
      'loaded_instances': [
        {
          'id': 'big:2',
          'config': {'context_length': 8192},
        },
      ],
    },
  ],
};

void main() {
  group('LmStudioClient', () {
    late http.Request sent;
    LmStudioClient client(Object reply, [int status = 200]) => LmStudioClient(
      Map.of(_connection),
      client: MockClient((r) async {
        sent = r;
        return _json(reply, status);
      }),
    );

    test('sends the token and only the chosen load options', () async {
      await client({
        'status': 'loaded',
      }).load('qwen/qwen3-4b', {'context_length': 8192});
      expect(sent.method, 'POST');
      expect('${sent.url}', 'http://192.168.1.10:1234/api/v1/models/load');
      expect(sent.headers['Authorization'], 'Bearer secret');
      expect(jsonDecode(sent.body), {
        'model': 'qwen/qwen3-4b',
        'context_length': 8192,
      });
    });

    test('unloads by instance and escapes job IDs', () async {
      await client({'instance_id': 'big:2'}).unload('big:2');
      expect(sent.url.path, '/api/v1/models/unload');
      expect(jsonDecode(sent.body), {'instance_id': 'big:2'});
      await client({'status': 'downloading'}).downloadStatus('../load');
      expect(
        sent.url.toString(),
        'http://192.168.1.10:1234/api/v1/models/download/status/..%2Fload',
      );
    });

    test('downloads an exact repository and quantization', () async {
      await client({
        'job_id': 'job_1',
        'status': 'downloading',
      }).download('https://huggingface.co/a/b', quantization: 'Q4_K_M');
      expect(jsonDecode(sent.body), {
        'model': 'https://huggingface.co/a/b',
        'quantization': 'Q4_K_M',
      });
      await client({
        'status': 'already_downloaded',
      }).download('https://huggingface.co/a/b');
      expect(jsonDecode(sent.body), {'model': 'https://huggingface.co/a/b'});
    });

    test('omits authorization without a token', () async {
      await LmStudioClient(
        {..._connection, 'token': ''},
        client: MockClient((r) async {
          sent = r;
          return _json(_installed);
        }),
      ).models();
      expect(sent.headers.containsKey('Authorization'), isFalse);
    });

    test('shows LM Studio’s own reason, with a fallback', () {
      Matcher says(String text) => throwsA(
        isA<OakError>().having((e) => e.message, 'message', contains(text)),
      );
      expect(
        client({
          'error': {'message': 'Not enough memory'},
        }, 500).load('big'),
        says('Not enough memory'),
      );
      expect(client({'error': 'No such model'}, 400).load('x'), says('No such'));
      expect(client({}, 401).models(), says('rejected the token'));
      expect(client({'unexpected': 1}).models(), says('0.4.0'));
    });
  });

  group('LmStudioManager', () {
    test('follows a job to completion and refreshes the chat list', () async {
      var refreshed = 0;
      final replies = [
        {
          'status': 'downloading',
          'downloaded_bytes': 50,
          'total_size_bytes': 200,
          'bytes_per_second': 25,
        },
        {'status': 'completed', 'total_size_bytes': 200},
      ];
      final manager = LmStudioManager(
        connection: () => Map.of(_connection),
        refresh: () async => refreshed++,
        pollEvery: const Duration(days: 1),
        client: MockClient((r) async {
          if (r.method == 'POST') {
            return _json({'job_id': 'job_1', 'status': 'downloading'});
          }
          return r.url.path.contains('status')
              ? _json(replies.removeAt(0))
              : _json(_installed);
        }),
      );
      addTearDown(manager.dispose);
      await manager.download(
        const HubVariant(
          repo: 'a/b',
          label: 'Q4_K_M',
          size: 200,
          quantization: 'Q4_K_M',
        ),
      );
      final job = manager.downloads.single;
      await manager.poll();
      expect(job.progress, .25);
      expect(job.speed, 25);
      expect(refreshed, 0);
      await manager.poll();
      expect(job.status, 'completed');
      expect(job.progress, 1);
      expect(job.speed, isNull);
      expect(refreshed, 1);
    });

    test('keeps a job through an outage and gives up when forgotten', () async {
      var reply = _json({'error': 'busy'}, 500);
      final manager = LmStudioManager(
        connection: () => Map.of(_connection),
        refresh: () async {},
        pollEvery: const Duration(days: 1),
        client: MockClient(
          (r) async => r.method == 'POST'
              ? _json({'job_id': 'job_1', 'status': 'downloading'})
              : reply,
        ),
      );
      addTearDown(manager.dispose);
      await manager.download(
        const HubVariant(repo: 'a/b', label: 'MLX', size: 200),
      );
      await manager.poll();
      expect(manager.reconnecting, isTrue);
      expect(manager.downloads.single.active, isTrue);
      reply = _json({}, 404);
      await manager.poll();
      expect(manager.downloads.single.status, 'unknown');
    });
  });

  group('HubRepo', () {
    HubRepo parse(List<(String, int)> files) => HubRepo.parse('a/b', {
      'siblings': [
        for (final (name, size) in files) {'rfilename': name, 'size': size},
      ],
    }, mlx: false);

    test('adds split files, sorts by size and finds quantizations', () {
      final repo = parse([
        ('m-F16.gguf', 900),
        ('UD-Q4_K_XL/m-UD-Q4_K_XL-00001-of-00002.gguf', 300),
        ('UD-Q4_K_XL/m-UD-Q4_K_XL-00002-of-00002.gguf', 200),
        ('m.q2_k.gguf', 100),
        ('mmproj-F16.gguf', 5),
        ('imatrix_unsloth.gguf', 1),
        ('README.md', 1),
      ]);
      expect(repo.vision, isTrue);
      expect(repo.variants.map((v) => (v.label, v.size, v.parts)), [
        ('Q2_K', 100, 1),
        ('UD-Q4_K_XL', 500, 2),
        ('F16', 900, 1),
      ]);
      expect(repo.variants.every((v) => v.blocked == null), isTrue);
    });

    test('blocks files LM Studio could confuse or that are incomplete', () {
      final repo = parse([
        ('one-Q4_0.gguf', 1),
        ('two-Q4_0.gguf', 2),
        ('m-Q8_0-00001-of-00002.gguf', 3),
        ('mystery.gguf', 4),
      ]);
      expect(repo.variants.every((v) => v.blocked != null), isTrue);
      expect(parse([('mystery.gguf', 4)]).variants.single.blocked, isNull);
    });
  });

  for (final brightness in Brightness.values) {
    for (final (width, scale) in [(320.0, 2.0), (900.0, 1.0)]) {
      testWidgets('${brightness.name} $width px at ${scale}x text', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        addTearDown(tester.view.reset);
        final posts = <http.Request>[];
        final manager = LmStudioManager(
          connection: () => Map.of(_connection),
          refresh: () async {},
          client: MockClient((r) async {
            if (r.method == 'POST') posts.add(r);
            return _json(r.method == 'POST' ? {'status': 'loaded'} : _installed);
          }),
        );
        addTearDown(manager.dispose);
        final searches = <Uri>[];
        final hub = HubClient(
          MockClient((r) async {
            if (r.url.path != '/api/models') {
              return _json({
                'siblings': [
                  {'rfilename': 'm-Q4_K_M.gguf', 'size': 2000000000},
                  {'rfilename': 'm-Q8_0.gguf', 'size': 4000000000},
                ],
              });
            }
            searches.add(r.url);
            return _json([
              {
                'id': 'unsloth/Some-Very-Long-Model-Name-35B-GGUF',
                'downloads': 42293579,
                'likes': 10,
                'gated': false,
              },
              {'id': 'x/gated', 'gated': 'auto'},
            ]);
          }),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: LmStudioView(title: 'Home PC', manager: manager, hub: hub),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Load'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.ensureVisible(find.text('Load'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Load'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '99999');
        await tester.ensureVisible(find.text('Load model'));
        await tester.tap(find.text('Load model'));
        await tester.pumpAndSettle();
        expect(find.text('Enter a number from 1 to 40960.'), findsOneWidget);
        await tester.enterText(find.byType(TextField).first, '4096');
        await tester.ensureVisible(find.text('Load model'));
        await tester.tap(find.text('Load model'));
        await tester.pumpAndSettle();
        expect(jsonDecode(posts.single.body), {
          'model': 'qwen/qwen3-4b',
          'context_length': 4096,
        });

        await tester.tap(find.text('Discover'));
        await tester.pumpAndSettle();
        expect(searches.last.queryParameters['sort'], 'downloads');
        expect(find.text('gated'), findsNothing);
        final row = find.text('Some-Very-Long-Model-Name-35B-GGUF');
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expect(find.text('2.0 GB – 4.0 GB'), findsOneWidget);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.text('Q4_K_M'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
