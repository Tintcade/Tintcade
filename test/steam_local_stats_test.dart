import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/steam.dart';

void main() {
  test('playtime and last start are read from localconfig', () {
    final played = parseSteamPlayed('''
"UserLocalConfigStore"
{
	"software"
	{
		"Valve"
		{
			"Steam"
			{
				"apps"
				{
					"730" { "LastPlayed" "1730655617" "Playtime" "125" }
					"10" { "LastPlayed" "86400" "Playtime" "7" }
					"20" { "LastPlayed" "0" }
					"30" { "cloud" { "last_sync_state" "synchronized" } }
					"junk" { "Playtime" "9" }
				}
			}
		}
	}
	"apps" { "99" { "Playtime" "5" } }
}
''');
    expect(played.keys, [730, 10]);
    expect(played[730], (minutes: 125, lastPlayedAt: 1730655617));
    expect(played[10], (minutes: 7, lastPlayedAt: null));
    expect(parseSteamPlayed(''), isEmpty);
  });

  test('achievements are read from the library cache', () {
    Map<String, Object> item(String id, {bool done = false, bool hidden = false}) => {
          'strID': id,
          'strName': 'Name $id',
          'strDescription': 'About $id',
          'strImage':
              'https://steamloopback.host/clientassets/achievements/730/ab.jpg',
          'bAchieved': done,
          'bHidden': hidden,
          'rtUnlocked': done ? 1730655617 : 0,
        };
    final data = parseSteamLibraryAchievements(jsonEncode([
      ['achievementmap', {'data': '[]'}],
      [
        'achievements',
        {
          'data': {
            'nTotal': 5,
            'nAchieved': 1,
            'vecHighlight': [item('A', done: true, hidden: true)],
            'vecAchievedHidden': [item('A', done: true, hidden: true)],
            'vecUnachieved': [item('B'), item('C', hidden: true)],
          },
        },
      ],
    ]))!;
    expect((data.unlocked, data.total), (1, 5));
    expect(data.items.map((i) => i.id), ['A', 'B', 'C']);
    expect(data.items.first.icon, '$steamAchievementIcons/730/ab.jpg');
    expect(data.items.first.unlockedAt, isNotNull);
    expect(data.items.last.description, 'Hidden achievement');
    expect(parseSteamLibraryAchievements('[["badge",{}]]'), isNull);
  });

  test('only the active account is read', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    for (final account in ['1', '2']) {
      final dir = Directory('${root.path}/userdata/$account/config');
      await dir.create(recursive: true);
      await File('${dir.path}/localconfig.vdf').writeAsString('');
    }
    final first = steamId64FromAccountId('1')!;
    final second = steamId64FromAccountId('2')!;
    await Directory('${root.path}/config').create();
    await File('${root.path}/config/loginusers.vdf').writeAsString('''
"users"
{
	"$first" { "Timestamp" "100" }
	"$second" { "Timestamp" "200" "AccountName" "bob_login" "PersonaName" "Bob" }
}
''');
    final active = activeSteamLocalAccount(root.path);
    expect((active.login, active.name), ('bob_login', 'Bob'));
    expect(steamLocalUserConfig(root.path)?.path, contains('/userdata/2/'));
  });
}
