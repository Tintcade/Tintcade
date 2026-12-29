import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/steam.dart';

List<int> _u32(int value) =>
    (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
List<int> _text(String value) => [...utf8.encode(value), 0];

/// Binary KeyValues, with keys spelled out or taken from [table].
List<int> _vdf(Map<String, Object> map, [List<String>? table]) => [
      for (final MapEntry(:key, :value) in map.entries) ...[
        switch (value) { Map() => 0, String() => 1, _ => 2 },
        if (table == null)
          ..._text(key)
        else
          ..._u32(
            table.contains(key)
                ? table.indexOf(key)
                : (table..add(key)).length - 1,
          ),
        ...switch (value) {
          Map<String, Object>() => _vdf(value, table),
          String() => _text(value),
          _ => _u32(value as int),
        },
      ],
      8,
    ];

Map<String, Object> _app(
  int id,
  String name,
  String type, [
  Map<String, Object> more = const {},
  String? folder,
]) =>
    {
      'appinfo': {
        'appid': id,
        'common': {'name': name, 'type': type, ...more},
        if (folder != null) 'config': {'installdir': folder},
      },
    };

final _apps = {
  10: _app(10, 'Bought and played', 'Game', {
    'oslist': 'windows,linux',
    'category': {'category_8': 1},
  }, 'Bought'),
  11: _app(11, 'Bought, never started', 'game'),
  12: _app(12, 'Free, played', 'game'),
  13: _app(13, 'Free, never played', 'game'),
  14: _app(14, 'Soundtrack', 'music'),
  15: _app(15, 'Proton 9.0', 'tool'),
};

Uint8List _sharded() {
  final table = <String>[];
  final index = <int>[], values = <int>[];
  for (final MapEntry(:key, :value) in _apps.entries) {
    final data = [...List.filled(20, 9), ..._vdf(value, table)];
    index.addAll([
      ..._u32(key),
      ..._u32(values.length),
      ..._u32(data.length),
      ...List.filled(68, 0),
    ]);
    values.addAll(data);
  }
  final strings = [for (final key in table) ..._text(key)];
  return Uint8List.fromList([
    for (final value in [
      0x0756442a, 1, 0, 256, _apps.length, //
      index.length, table.length, strings.length, values.length, 0, 0,
    ])
      ..._u32(value),
    ...index,
    ...strings,
    ...values,
  ]);
}

Uint8List _single({required bool withTable}) {
  final table = <String>[];
  final entries = <int>[];
  for (final MapEntry(:key, :value) in _apps.entries) {
    final data = _vdf(value, withTable ? table : null);
    entries.addAll([
      ..._u32(key),
      ..._u32(60 + data.length),
      ...List.filled(60, 0),
      ...data,
    ]);
  }
  entries.addAll(_u32(0));
  return Uint8List.fromList([
    ..._u32(withTable ? 0x07564429 : 0x07564428),
    ..._u32(1),
    if (withTable) ...[..._u32(16 + entries.length), ..._u32(0)],
    ...entries,
    if (withTable) ...[
      ..._u32(table.length),
      for (final key in table) ..._text(key),
    ],
  ]);
}

Uint8List _packages(Map<int, (int, List<int>)> packages) => Uint8List.fromList([
      ..._u32(0x06565528),
      ..._u32(1),
      for (final MapEntry(:key, :value) in packages.entries) ...[
        ..._u32(key),
        ...List.filled(32, 0),
        ..._vdf({
          '$key': {
            'packageid': key,
            'billingtype': value.$1,
            'appids': {
              for (final (i, app) in value.$2.indexed) '$i': app,
            },
          },
        }),
      ],
      ..._u32(0xffffffff),
    ]);

void main() {
  test('every app cache format gives names and types', () {
    for (final bytes in [
      _sharded(),
      _single(withTable: true),
      _single(withTable: false),
    ]) {
      final apps = parseSteamAppInfo(bytes);
      expect(apps.keys, _apps.keys);
      expect(
        apps[10],
        (
          name: 'Bought and played',
          type: 'game',
          vac: true,
          linux: true,
          installDir: 'Bought',
        ),
      );
      expect(apps[11]!.vac, isFalse);
      expect(apps[11]!.linux, isFalse);
      expect(apps[14]!.type, 'music');
      expect(apps[14]!.installDir, isEmpty);
    }
    expect(parseSteamAppInfo(Uint8List(64)), isEmpty);
  });

  test('the library is what this account can be shown to own', () async {
    final root = await Directory.systemTemp.createTemp('steam-library-');
    addTearDown(() => root.delete(recursive: true));
    final cache = Directory('${root.path}/appcache/appinfo');
    await cache.create(recursive: true);
    await File('${cache.path}/appinfo_00.vdf').writeAsBytes(_sharded());
    await File('${root.path}/appcache/packageinfo.vdf').writeAsBytes(
      _packages({
        100: (10, [10, 11, 14, 15]),
        101: (12, [12, 13]),
      }),
    );
    Future<void> user(String id, String apps) async {
      final file = File('${root.path}/userdata/$id/config/localconfig.vdf');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" '
        '{ "apps" { $apps } } } } }',
      );
    }

    await user(
      '1',
      '"10" { "Playtime" "90" "LastPlayed" "1700000000" } '
          '"12" { "Playtime" "5" } "13" { "cloud" { } }',
    );
    List<int> owned(String id, [List<SteamGame> known = const []]) => [
          for (final game
              in readSteamLocalLibrary(root.path, id, known: known))
            game.appid,
        ];
    expect(owned('1'), [10, 11, 12]);
    final first = readSteamLocalLibrary(root.path, '1').first;
    expect((first.name, first.playtimeMinutes), ('Bought and played', 90));
    expect(first.lastPlayedAt, 1700000000);

    // With a second person on this Steam, 11 could belong to either.
    await user('2', '"12" { "Playtime" "7" }');
    expect(owned('1'), [10, 12]);
    expect(owned('2'), [12]);

    // Known from before: kept while a licence for it is around.
    SteamGame known(int id) => SteamGame(
          appid: id,
          name: 'Known $id',
          playtimeMinutes: 0,
          cover: '',
          wide: '',
        );
    expect(owned('1', [known(11), known(99)]), [10, 12, 11]);
  });
}
