import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/speed_limit.dart';

void main() {
  late HttpServer site;
  late SpeedLimiter limiter;
  var limit = 0;
  setUp(() async {
    site = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    site.listen((request) async {
      expect(request.headers.value('proxy-authorization'), isNull);
      if (request.method == 'POST') {
        await request.response.addStream(request);
      } else {
        request.response.add(List.filled(500000, 7));
      }
      await request.response.close();
    });
    limiter = await SpeedLimiter.start(() => limit);
  });
  tearDown(() async {
    await limiter.close();
    await site.close(force: true);
  });

  Future<(String, int)> curl(List<String> arguments, {bool known = true}) async {
    final clock = Stopwatch()..start();
    final result = await Process.run(
      'curl',
      ['-s', '-o', '-', ...arguments, 'http://127.0.0.1:${site.port}/a?b=c'],
      environment: known
          ? limiter.environment
          : {
              for (final entry in limiter.environment.entries)
                entry.key: entry.value.replaceFirst('tintcade:', 'tintcade:x'),
            },
    );
    return ('${result.stdout}', clock.elapsedMilliseconds);
  }

  test('all downloads together keep to the limit', () async {
    limit = 0;
    final (whole, _) = await curl([]);
    expect(whole.length, 500000);
    // A megabyte each second.
    limit = 8000;
    for (final how in [<String>[], ['--proxytunnel']]) {
      final clock = Stopwatch()..start();
      final all = await Future.wait([curl(how), curl(how), curl(how)]);
      expect([for (final (text, _) in all) text.length],
          [500000, 500000, 500000]);
      expect(clock.elapsedMilliseconds, inInclusiveRange(1350, 2600));
    }
  });

  test('what is sent arrives, and nobody else gets through', () async {
    limit = 8000;
    expect((await curl(['-d', 'hello'])).$1, 'hello');
    expect((await curl(['-d', 'hello', '--proxytunnel'])).$1, 'hello');
    expect((await curl([], known: false)).$1, isEmpty);
  });
}
