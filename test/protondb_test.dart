import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/protondb.dart';

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('protondb-'));
  tearDown(() => root.delete(recursive: true));
  File cache() => File('${root.path}/protondb.json');

  test('ratings are looked up once and remembered', () async {
    var requests = 0;
    Future<({int status, String body})> fetch(int appid) async {
      requests++;
      return switch (appid) {
        570 => (status: 200, body: '{"tier":"gold","total":365,"score":0.69}'),
        10 => (status: 200, body: '{"tier":"pending","total":1}'),
        20 => (status: 404, body: ''),
        _ => (status: 503, body: 'busy'),
      };
    }

    final db = ProtonDb(cacheFile: cache(), fetch: fetch);
    final both = await Future.wait([db.rating(570), db.rating(570)]);
    expect(both.map((r) => r!.label), ['Gold', 'Gold']);
    expect(both.first!.reports, 365);
    expect(requests, 1);
    expect((await db.rating(10))!.known, isFalse);
    expect((await db.rating(20))!.known, isFalse);
    expect(await db.rating(30), isNull);
    expect(requests, 4);
    await db.rating(20);
    expect(requests, 4, reason: 'unknown games are remembered too');
    await db.rating(30);
    expect(requests, 5, reason: 'failures are tried again');

    await Future<void>.delayed(const Duration(milliseconds: 2300));
    final later = ProtonDb(
      cacheFile: cache(),
      fetch: (_) => throw const SocketException('offline'),
    );
    expect((await later.rating(570))!.tier, 'gold');
    final expired = ProtonDb(
      cacheFile: cache(),
      maxAge: Duration.zero,
      fetch: (_) => throw const SocketException('offline'),
    );
    expect((await expired.rating(570))!.tier, 'gold');
  });

  test('at most two lookups run at once', () async {
    var active = 0;
    var most = 0;
    final db = ProtonDb(
      cacheFile: cache(),
      fetch: (_) async {
        active++;
        if (active > most) most = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return (status: 404, body: '');
      },
    );
    await Future.wait([for (var id = 1; id <= 12; id++) db.rating(id)]);
    expect(most, 2);
  });
}
