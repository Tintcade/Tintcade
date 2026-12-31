import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/assistant.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/platform.dart' show errorText;

void main() {
  test('needs everything a service asks for', () {
    AssistantTarget? target(String service,
            {String key = '', String address = '', String model = ''}) =>
        assistantTarget(AssistantConfig(
            service: service, key: key, address: address, model: model));
    expect(target('off'), isNull);
    expect(target('gemini'), isNull);
    expect(target('gemini', key: 'k')!.url.path, endsWith('/openai/chat/completions'));
    expect(target('ollama')!.model, 'qwen3-vl:8b');
    expect(target('other', address: 'https://ai.example/v1/'), isNull);
    expect(target('other', address: 'https://ai.example/v1/', model: 'm')!.url,
        Uri.parse('https://ai.example/v1/chat/completions'));
    expect(target('other', address: 'http://ai.example/v1', model: 'm'), isNull);
    expect(target('other', address: 'http://192.168.1.5:80/v1', model: 'm'), isNotNull);
    expect(target('other', address: 'nonsense', model: 'm'), isNull);
  });

  test('settings survive being saved', () {
    final config = normalizeConfig(Config.defaultConfig
        .copyWith(
          assistant: const AssistantConfig(service: 'other', key: 'k', model: 'm'),
        )
        .toJson());
    expect(config.assistant.service, 'other');
    expect(config.assistant.key, 'k');
    expect(normalizeConfig({'assistant': {'service': 'x'}}).assistant.service, 'off');
  });

  group('with a server', () {
    late HttpServer server;
    late AssistantTarget target;
    final asked = <Map<String, dynamic>>[];
    final keys = <String?>[];
    var status = 200;
    Object reply = '';

    setUp(() async {
      asked.clear();
      keys.clear();
      status = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        keys.add(request.headers.value('authorization'));
        asked.add(jsonDecode(await utf8.decodeStream(request))
            as Map<String, dynamic>);
        request.response.statusCode = status;
        request.response.write(jsonEncode(reply));
        await request.response.close();
      });
      target = assistantTarget(AssistantConfig(
        service: 'other',
        address: 'http://127.0.0.1:${server.port}/v1',
        model: 'm',
        key: 'secret',
      ))!;
    });
    tearDown(() => server.close(force: true));

    Object answer(String text) => {
          'choices': [
            {
              'message': {'role': 'assistant', 'content': text},
            },
          ],
        };

    test('sends the picture and remembers the conversation', () async {
      final assistant = Assistant('Lantern Coast');
      reply = answer('<think>hm</think>**Turn** left.\n* Then go up.');
      expect(await assistant.ask(target, 'Where to?', picture: [1, 2, 3]),
          'Turn left.\n• Then go up.');
      expect(keys.single, 'Bearer secret');
      final first = asked.single['messages'] as List;
      expect(first.first['content'], contains('Lantern Coast'));
      expect(first.last['content'][1]['image_url']['url'],
          'data:image/jpeg;base64,AQID');

      reply = answer('Yes.');
      await assistant.ask(target, 'Sure?');
      expect((asked.last['messages'] as List).map((item) => item['role']),
          ['system', 'user', 'assistant', 'user']);

      final late = assistant.ask(target, 'Still there?');
      assistant.clear();
      expect(await late, isNull);
      await assistant.ask(target, 'New');
      expect(asked.last['messages'], hasLength(2));
    });

    test('says what went wrong', () async {
      Future<String> error() async {
        try {
          await Assistant('Game').ask(target, 'Hi');
        } catch (problem) {
          return errorText(problem);
        }
        return '';
      }

      status = 400;
      reply = [
        {
          'error': {'message': 'API key not valid.'},
        },
      ];
      expect(await error(), contains('did not accept the key'));
      status = 429;
      expect(await error(), contains('limit'));
      status = 404;
      expect(await error(), contains('no model called m'));
      status = 500;
      reply = {'error': 'Out of memory'};
      expect(await error(), 'Out of memory');
      status = 200;
      reply = {'choices': <Object>[]};
      expect(await error(), contains('gave no answer'));
      await server.close(force: true);
      expect(await error(), contains('Could not reach'));
    });
  });
}
