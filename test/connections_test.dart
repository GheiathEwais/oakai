import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/connections.dart';

void main() {
  group('Gateway.lmOrigin', () {
    test('normalizes pasted LAN addresses and API roots to one origin', () {
      final server = Uri.parse('http://192.168.1.10:1234');
      for (final path in ['', '/', '/v1', '/v1/', '/api/v1', '/api/v1/']) {
        expect(
          Gateway.lmOrigin(' 192.168.1.10:1234$path ', phone: true),
          server,
        );
        expect(Gateway.lmOrigin('$server$path', phone: true), server);
      }
    });

    test('accepts private IPv4 ranges and secure named servers', () {
      for (final host in ['10.0.0.1', '172.16.0.1', '172.31.255.254']) {
        expect(Gateway.lmOrigin('$host:1234', phone: true).host, host);
      }
      expect(
        Gateway.lmOrigin('https://models.example.org:8443/v1', phone: true),
        Uri.parse('https://models.example.org:8443'),
      );
    });

    test('explains why the server must use its LAN address on a phone', () {
      for (final host in ['localhost', '127.0.0.1', '0.0.0.0', '[::1]']) {
        expect(
          () => Gateway.lmOrigin('http://$host:1234', phone: true),
          throwsA(
            isA<OakError>().having(
              (e) => e.message,
              'message',
              contains('Serve on Local Network'),
            ),
          ),
          reason: host,
        );
      }
      expect(
        Gateway.lmOrigin('localhost:1234', phone: false),
        Uri.parse('http://localhost:1234'),
      );
    });

    test('rejects public HTTP, invalid addresses and embedded credentials', () {
      for (final address in [
        'http://models.example.org',
        'http://192.0.2.1',
        '172.15.255.255:1234',
        '172.32.0.1:1234',
        '192.168.0.256:1234',
        '',
        'http://:1234',
        '10.0.0.1:0',
        '10.0.0.1:65536',
        'ftp://10.0.0.1:1234',
        'https://user@models.example.org',
        'https://models.example.org/v1?debug=true',
        'https://models.example.org/#settings',
        'http://10.0.0.1:1234/v1/chat/completions',
      ]) {
        expect(
          () => Gateway.lmOrigin(address, phone: true),
          throwsA(isA<OakError>()),
          reason: address,
        );
      }
    });
  });

  group('Gateway.localModels', () {
    const catalog = [
      {'type': 'embedding', 'key': 'vectors'},
      {'type': 'llm', 'key': 'downloaded'},
      {
        'type': 'llm',
        'key': 'chat',
        'display_name': 'Chat model',
        'loaded_instances': [
          {'id': 'custom'},
          {'id': 'private'},
        ],
      },
    ];

    test('enables a visible custom instance and lists unloaded downloads', () {
      final models = Gateway.localModels(catalog, {
        'vectors',
        'chat',
        'custom',
      }, '');
      expect(models.map((m) => m['id']), ['custom', 'downloaded', 'chat']);
      expect(models.first['name'], 'custom');
      expect(models.first['loaded'], isTrue);
      expect(models.first['enabled'], isTrue);
      expect(models.last['loaded'], isFalse);
      expect(models.last['enabled'], isFalse);
    });

    test('recognizes a running model visible only by its catalog key', () {
      final model = Gateway.localModels(catalog, {'chat'}, '').first;
      expect(model['id'], 'chat');
      expect(model['name'], 'Chat model');
      expect(model['loaded'], isTrue);
      expect(model['enabled'], isTrue);
    });

    test('requires explicit selection for an unloaded model', () {
      // LM Studio omits unloaded models from /v1/models when just-in-time
      // loading is off, so the catalog entry alone makes one selectable.
      final model = Gateway.localModels(catalog, {}, '').single;
      expect(model['available'], isTrue);
      expect(model['loaded'], isFalse);
      expect(model['enabled'], isFalse);
      final choices = Gateway.localModels(catalog, {
        'downloaded',
        'custom',
      }, 'downloaded');
      expect(choices.first['id'], 'downloaded');
      expect(choices.first['enabled'], isTrue);
      expect(choices.last['enabled'], isFalse);
    });

    test('keeps the details needed to choose and manage a model', () {
      final model = Gateway.localModels([
        {
          'type': 'llm',
          'key': 'qwen/qwen3-4b',
          'publisher': 'qwen',
          'size_bytes': 2279145003,
          'params_string': '4B',
          'max_context_length': 40960,
          'format': 'gguf',
          'quantization': {'name': 'Q4_K_M', 'bits_per_weight': 4},
          'capabilities': {'vision': false, 'trained_for_tool_use': true},
          'loaded_instances': [],
        },
      ], {}, '').single;
      expect(model, containsPair('vision', false));
      expect(model, containsPair('size_bytes', 2279145003));
      expect(model, containsPair('params_string', '4B'));
      expect(model, containsPair('quantization', 'Q4_K_M'));
      expect(model, containsPair('max_context_length', 40960));
      expect(model, containsPair('format', 'gguf'));
      expect(model, containsPair('publisher', 'qwen'));
    });

    test('connects to an empty server but rejects a missing preference', () {
      expect(Gateway.localModels([catalog.first], {'vectors'}, ''), isEmpty);
      expect(
        () => Gateway.localModels(catalog, {'custom'}, 'private'),
        throwsA(
          isA<OakError>().having(
            (e) => e.message,
            'message',
            contains('Model ID'),
          ),
        ),
      );
    });
  });

  group('messageWithFiles', () {
    test('leaves plain text and messages with no files unchanged', () {
      const text = '  First line\nSecond line\n';
      expect(messageWithFiles({'text': text}), text);
      expect(messageWithFiles({'text': text, 'files': []}), text);
    });

    test('preserves document order, Unicode and Markdown without metadata', () {
      const message = {
        'text': 'Compare these.',
        'files': [
          {'name': 'Résumé.txt', 'text': 'One\nTwo', 'size': 7},
          {'name': 'Notes.md', 'text': '# Title\n\n- Detail'},
        ],
      };
      expect(
        messageWithFiles(message),
        'Compare these.\n\n'
        'Attached document: Résumé.txt\nOne\nTwo\n\n'
        'Attached document: Notes.md\n# Title\n\n- Detail',
      );
    });
  });
}
