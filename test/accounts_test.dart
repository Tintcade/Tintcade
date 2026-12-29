import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';

void main() {
  test('switching Steam accounts only changes who Steam signs in', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final alice = steamId64FromAccountId('1')!;
    final bob = steamId64FromAccountId('2')!;
    final users = File('${dir.path}/config/loginusers.vdf');
    await users.parent.create();
    await users.writeAsString('''
"users"
{
	"$alice"
	{
		"AccountName"		"alice"
		"PersonaName"		"Alice {A}"
		"RememberPassword"		"1"
		"AutoLogin"		"1"
		"timestamp"		"200"
	}
	"$bob"
	{
		"AccountName"		"bob"
		"PersonaName"		"Bob"
		"RememberPassword"		"0"
		"AutoLogin"		"0"
		"timestamp"		"100"
	}
}
''');
    final registry = File('${dir.path}/registry.vdf');
    await registry.writeAsString(
      '"Registry" { "HKCU" { "Software" { "Valve" { "Steam" {\n'
      '"language"  "english"\n"AutoLoginUser"  "alice"\n} } } } }',
    );

    expect(readSteamLocalAccounts(dir.path).map((a) => (a.name, a.remembered)), [
      ('Alice {A}', true),
      ('Bob', false),
    ]);
    expect(activeSteamLocalAccount(dir.path).id, alice);

    await writeSteamAutoLogin(
      'bob',
      root: dir.path,
      registry: registry,
      now: DateTime.fromMillisecondsSinceEpoch(300000),
    );
    expect(activeSteamLocalAccount(dir.path).id, bob);
    final text = await users.readAsString();
    expect(RegExp('"AutoLogin"\\s+"1"').allMatches(text), hasLength(1));
    expect(text, contains('"timestamp"\t\t"200"'));
    expect(text, contains('"timestamp"\t\t"300"'));
    expect(text, contains('"PersonaName"\t\t"Alice {A}"'));
    expect(await registry.readAsString(), contains('"AutoLoginUser"  "bob"'));
    expect(await registry.readAsString(), contains('"language"  "english"'));
    expect(
      await File('${users.path}.tintcade-backup').readAsString(),
      isNot(contains('"300"')),
    );

    // Adding an account: Steam asks who is playing.
    await writeSteamAutoLogin(null, root: dir.path, registry: registry);
    expect(await registry.readAsString(), contains('"AutoLoginUser"  ""'));
    expect(await users.readAsString(), isNot(matches('"AutoLogin"\\s+"1"')));

    // A Steam that has never signed anyone in has no such line yet.
    await registry.writeAsString('"Valve"\n{\n"Steam"\n{\n}\n}');
    await writeSteamAutoLogin('alice', root: dir.path, registry: registry);
    expect(
      await registry.readAsString(),
      matches(RegExp(r'"Steam"\s*\{\s*"AutoLoginUser"\s+"alice"\s*\}')),
    );
  });

  test('a Steam without any login has no accounts', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    expect(readSteamLocalAccounts(dir.path), isEmpty);
    expect(activeSteamLocalAccount(dir.path).id, isNull);
    await writeSteamAutoLogin(
      null,
      root: dir.path,
      registry: File('${dir.path}/missing.vdf'),
    );
    expect(await dir.list().isEmpty, isTrue);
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
