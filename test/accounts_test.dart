import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';

void main() {
  test('steam switches between saved accounts', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/steam-accounts.json').writeAsString(jsonEncode({
      'accounts': [
        {
          'id': '1',
          'name': 'Alice',
          'avatar': 'a.png',
          'accessToken': 't1',
          'webCookie': 'c1',
        },
        {
          'id': '2',
          'name': 'Bob',
          'avatar': 'b.png',
          'accessToken': 't2',
          'webCookie': 'c2',
        },
      ],
    }));
    await File('${dir.path}/steam.json').writeAsString(jsonEncode({
      'id': '1',
      'name': 'Alice',
      'avatar': 'a.png',
      'accessToken': 't1',
      'webCookie': 'c1',
    }));

    var list = await steamSavedAccounts(dir: dir);
    expect(list.map((account) => account.name), ['Alice', 'Bob']);

    final switched = await switchSteamAccount('2', dir: dir);
    expect(switched.name, 'Bob');
    final active = jsonDecode(await File('${dir.path}/steam.json').readAsString());
    expect(active['id'], '2');

    await steamLogout(dir: dir);
    expect(await File('${dir.path}/steam.json').exists(), isFalse);
    list = await steamSavedAccounts(dir: dir);
    expect(list.map((account) => account.name), ['Alice']);

    await expectLater(
      switchSteamAccount('2', dir: dir),
      throwsA(isA<PlatformExceptionText>()),
    );
  });

  test('epic switches between saved accounts', () async {
    final config = await Directory.systemTemp.createTemp();
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() async {
      await config.delete(recursive: true);
      await root.delete(recursive: true);
    });
    await File('${root.path}/user.json').writeAsString(jsonEncode({
      'account_id': 'e1',
      'displayName': 'Alice',
      'refresh_token': 'r1',
    }));
    await File('${config.path}/epic-accounts.json').writeAsString(jsonEncode({
      'accounts': [
        {
          'id': 'e1',
          'name': 'Alice',
          'user': {
            'account_id': 'e1',
            'displayName': 'Alice',
            'refresh_token': 'r1',
          },
        },
        {
          'id': 'e2',
          'name': 'Bob',
          'user': {
            'account_id': 'e2',
            'displayName': 'Bob',
            'refresh_token': 'r2',
          },
        },
      ],
    }));

    var list = await epicSavedAccounts(config: config, root: root.path);
    expect(list.map((account) => account.id), ['e1', 'e2']);

    final switched = await switchEpicAccount(
      'e2',
      config: config,
      root: root.path,
    );
    expect(switched.name, 'Bob');
    final active =
        jsonDecode(await File('${root.path}/user.json').readAsString());
    expect(active['account_id'], 'e2');

    await epicLogout(config: config, root: root.path);
    expect(await File('${root.path}/user.json').exists(), isFalse);
    list = await epicSavedAccounts(config: config, root: root.path);
    expect(list.map((account) => account.id), ['e1']);

    await expectLater(
      switchEpicAccount('e2', config: config, root: root.path),
      throwsA(isA<PlatformExceptionText>()),
    );
  });
}
