import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/steam.dart';

void main() {
  test('parses Steamworks overlay trace requests', () {
    const prefix = '00d4:trace:steamclient:winISteamFriends_SteamFriends017_';
    expect(
      parseSteamOverlayRequest('${prefix}ActivateGameOverlayToUser 0000')?.kind,
      SteamOverlayRequestKind.user,
    );
    expect(
      parseSteamOverlayRequest('${prefix}ActivateGameOverlayToWebPage 0000')
          ?.kind,
      SteamOverlayRequestKind.webPage,
    );
    expect(
      parseSteamOverlayRequest('${prefix}ActivateGameOverlayToStore 0000')
          ?.kind,
      SteamOverlayRequestKind.store,
    );
    expect(
      parseSteamOverlayRequest(
        '${prefix}ActivateGameOverlayInviteDialogConnectString 0000',
      )?.kind,
      SteamOverlayRequestKind.invite,
    );
    expect(
      parseSteamOverlayRequest(
        '${prefix}ActivateGameOverlayRemotePlayTogetherInviteDialog 0000',
      )?.kind,
      SteamOverlayRequestKind.remotePlay,
    );
    expect(
      parseSteamOverlayRequest('${prefix}ActivateGameOverlay 0000')?.kind,
      SteamOverlayRequestKind.overlay,
    );
    // Substring lookalikes and normal trace lines must not trigger the overlay.
    expect(
      parseSteamOverlayRequest('${prefix}ActivateGameOverlayToUserExtra'),
      isNull,
    );
    expect(parseSteamOverlayRequest('${prefix}GetFriendCount'), isNull);
  });

  test('reads the active Steam account and cached social lists', () async {
    final root = await Directory.systemTemp.createTemp('steam-overlay-social-');
    addTearDown(() => root.delete(recursive: true));
    final accountId = '39734283';
    final friendId = '39734284';
    final groupId = '103582790000000001';
    await File('${root.path}/config/loginusers.vdf').create(recursive: true);
    await File('${root.path}/config/loginusers.vdf').writeAsString('''
"users"
{
  "76561198000000011"
  {
    "AccountName" "player_one"
    "PersonaName" "player_one"
    "timestamp" "1700000100"
    "AutoLogin" "1"
  }
  "76561198000000013"
  {
    "AccountName" "other"
    "PersonaName" "Other"
    "timestamp" "1700000200"
  }
}
''');
    final local = File(
      '${root.path}/userdata/$accountId/config/localconfig.vdf',
    );
    await local.create(recursive: true);
    await local.writeAsString('''
"UserLocalConfigStore"
{
  "friends"
  {
    "$accountId"
    {
      "name" "player_one"
      "avatar" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    }
    "PersonaName" "player_one"
    "$friendId"
    {
      "name" "Alice"
      "avatar" "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    }
    "$groupId"
    {
      "name" "Tintcade Community"
      "tag" "TC"
      "avatar" "cccccccccccccccccccccccccccccccccccccccc"
    }
  }
}
''');
    final history = File('${root.path}/config/htmlcache/Default/History');
    await history.create(recursive: true);
    await history.writeAsString('');

    final social = readSteamLocalSocial(root.path);
    expect(social.user.id, '76561198000000011');
    expect(social.user.name, 'player_one');
    expect(
      social.user.avatar,
      endsWith('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa_full.jpg'),
    );
    expect(
      social.user.url,
      'https://steamcommunity.com/profiles/76561198000000011',
    );
    expect(social.friends, hasLength(1));
    expect(social.friends.single.id, '76561198000000012');
    expect(social.friends.single.name, 'Alice');
    expect(social.friends.single.group, isFalse);
    expect(social.groups, hasLength(1));
    expect(social.groups.single.id, groupId);
    expect(social.groups.single.name, 'Tintcade Community');
    expect(social.groups.single.group, isTrue);
    expect(social.find('76561198000000012')?.name, 'Alice');
    expect(social.find(groupId)?.group, isTrue);
    expect(social.historyPath, history.path);
  });

  test('Steam profile and group URLs are normalized safely', () {
    expect(
      steamProfileUrl('76561198000000011'),
      'https://steamcommunity.com/profiles/76561198000000011',
    );
    expect(
      steamProfileUrl('player_one'),
      'https://steamcommunity.com/id/player_one',
    );
    expect(steamProfileUrl('not a profile'), '');
    expect(
      steamGroupUrl('103582790000000001'),
      'https://steamcommunity.com/gid/103582790000000001',
    );
    expect(steamGroupUrl('abc'), '');
    expect(
      normalizeSteamProfileTarget(
        'https://steamcommunity.com/profiles/76561198000000011/',
      ),
      '76561198000000011',
    );
    expect(
      normalizeSteamProfileTarget('https://steamcommunity.com/id/foo_bar/'),
      'foo_bar',
    );
    expect(normalizeSteamProfileTarget('javascript:alert(1)'), '');
    expect(normalizeSteamProfileTarget('bad target'), '');
  });

  test('parses public Steam community profile XML', () {
    const xml = '''
<profile>
  <steamID><![CDATA[player_one]]></steamID>
  <realname><![CDATA[Sam]]></realname>
  <summary><![CDATA[Hello &amp; welcome]]></summary>
  <stateMessage><![CDATA[Online]]></stateMessage>
  <privacyState>public</privacyState>
  <avatarFull><![CDATA[https://avatars.fastly.steamstatic.com/abc_full.jpg]]></avatarFull>
</profile>
''';
    final profile = parseSteamProfileXml('76561198000000011', xml);
    expect(profile, isNotNull);
    expect(profile!.id, '76561198000000011');
    expect(profile.name, 'player_one');
    expect(profile.status, 'Online');
    expect(
      profile.avatar,
      'https://avatars.fastly.steamstatic.com/abc_full.jpg',
    );
    expect(profile.summary, 'Sam\nHello & welcome');
    expect(
      profile.url,
      'https://steamcommunity.com/profiles/76561198000000011',
    );
    expect(parseSteamProfileXml('76561198000000011', '<profile/>'), isNull);

    final playing = parseSteamProfileXml('76561198000000011', '''
<profile>
  <steamID><![CDATA[player_one]]></steamID>
  <stateMessage><![CDATA[In-Game<br/>Counter-Strike 2]]></stateMessage>
  <summary><![CDATA[First line<br><a href="https://example.com">a link</a>]]></summary>
</profile>
''')!;
    expect(playing.status, 'In-Game · Counter-Strike 2');
    expect(playing.summary, 'First line\na link');
  });

  test('reads Steam overlay shortcut from local config', () async {
    final root = await Directory.systemTemp.createTemp('steam-overlay-key-');
    addTearDown(() => root.delete(recursive: true));
    expect(resolveSteamOverlayShortcut(root.path), '<Shift>Tab');
    final local = File('${root.path}/userdata/123/config/localconfig.vdf');
    await local.create(recursive: true);
    await local.writeAsString('''
"UserLocalConfigStore"
{
  "InGameOverlayShortcutKey" "CTRL+SHIFT+TAB"
}
''');
    expect(resolveSteamOverlayShortcut(root.path), '<Control><Shift>Tab');
    expect(parseSteamShortcut('Shift+Tab'), '<Shift>Tab');
    expect(parseSteamShortcut('Alt+F1'), '<Alt>F1');
    expect(parseSteamShortcut('not-a-shortcut'), isNull);
  });

  test('overlay snapshot carries game, friends and shortcut data', () {
    const game = SteamOverlayGameInfo(
      appid: 730,
      name: 'Counter-Strike 2',
      playtime: '42 hours',
      achievementsUnlocked: 3,
      achievementsTotal: 10,
      achievements: [
        SteamOverlayAchievement(
          title: 'First Blood',
          description: 'Defeat an opponent.',
          unlocked: true,
        ),
      ],
    );
    const user = SteamOverlayProfile(
      id: '76561198000000011',
      name: 'player_one',
      url: 'https://steamcommunity.com/profiles/76561198000000011',
    );
    const snapshot = SteamOverlaySnapshot(
      game: game,
      user: user,
      friends: [SteamOverlayFriend(id: '76561198000000012', name: 'Alice')],
      groups: [
        SteamOverlayFriend(
          id: '103582790000000001',
          name: 'Tintcade',
          group: true,
        ),
      ],
      shortcut: 'Shift + Tab',
      social: SteamLocalSocial(user: user, friends: [], groups: []),
    );
    final json = snapshot.toJson();
    expect(json['appid'], 730);
    expect(json['shortcut'], 'Shift + Tab');
    expect((json['game'] as Map)['achUnlocked'], 3);
    expect((json['game'] as Map)['achievements'], hasLength(1));
    final friends = json['friends'] as List;
    expect(friends, hasLength(2));
    expect((friends[1] as Map)['group'], isTrue);
  });
}
