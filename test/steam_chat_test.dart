import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/steam.dart';

void main() {
  const friend = '76561198000000011';
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('chat-'));
  tearDown(() => dir.delete(recursive: true));

  Future<SteamChat> chat(String body) async {
    final file = File('${dir.path}/aurelia');
    await file.writeAsString('#!/bin/sh\n$body\n');
    await Process.run('chmod', ['755', file.path]);
    return AureliaChat((
      binary: file.path,
      configDir: dir,
      environment: {'AURELIA_CONFIG_DIR': dir.path, 'AURELIA_NO_DAEMON': '1'},
    ));
  }

  test('the conversation is read oldest first', () {
    final lines = parseSteamChat(jsonEncode([
      {'sender': 1, 'from_self': true, 'message': 'yes', 'timestamp': 20},
      {'sender': 2, 'from_self': false, 'message': 'on?', 'timestamp': 10},
      {'sender': 2, 'from_self': false, 'message': '', 'timestamp': 5},
    ]));
    expect(lines, [
      (text: 'on?', mine: false, time: 10),
      (text: 'yes', mine: true, time: 20),
    ]);
    expect(parseSteamChat('[]'), isEmpty);
  });

  test('messages are passed on as they are typed', () async {
    final out = '${dir.path}/args';
    final steam = await chat(
      'printf "%s\\n" "\$@" > "$out"; echo "\$AURELIA_NO_DAEMON" >> "$out"',
    );
    await steam.send(friend, '--help "a" \$HOME ğ');
    expect(await File(out).readAsLines(), [
      'chat', 'send', '--json', friend, '--', '--help "a" \$HOME ğ', '', //
    ]);
  });

  test('a refusal by Steam is shown', () async {
    final steam = await chat('echo \'{"error":"rate limited"}\' >&2; exit 1');
    await expectLater(
      steam.history(friend),
      throwsA(isA<PlatformExceptionText>()
          .having((e) => e.message, 'text', contains('rate limited'))),
    );
  });

  test('the running Steam takes messages without signing in', () async {
    final passed = <List<String>>[];
    final steam = LiveSteamChat('me', (number, to, text) {
      passed.add([number, to, text]);
    })
      ..ready = true;
    final sending = steam.send(friend, 'yes');
    expect(passed, [
      ['1', friend, 'yes'],
    ]);
    expect(steam.history(friend), isEmpty);
    steam.answered('1', sent: true);
    await sending;
    expect(
      [for (final line in steam.history(friend)) (line.text, line.mine)],
      [('yes', true)],
    );
    // The next game shows the same conversation, another account does not.
    expect(LiveSteamChat('me', (_, _, _) {}).history(friend), hasLength(1));
    expect(LiveSteamChat('other', (_, _, _) {}).history(friend), isEmpty);
  });

  test('received messages join the conversation without a sign-in', () async {
    final steam = LiveSteamChat('reader', (_, _, _) {})
      ..ready = true
      ..reading = true;
    final sending = steam.send(friend, 'hi');
    steam.answered('1', sent: true);
    await sending;
    steam.received(friend, 'hello');
    expect(
      [for (final line in steam.history(friend)) (line.text, line.mine)],
      [('hi', true), ('hello', false)],
    );
    steam.ready = false;
    expect(steam.reading, isFalse);
  });

  test('a message Steam did not take is not shown as sent', () async {
    final steam = LiveSteamChat('refused', (_, _, _) {})..ready = true;
    final refused = expectLater(
      steam.send(friend, 'a'),
      throwsA(isA<PlatformExceptionText>()),
    );
    steam.answered('1', sent: false);
    await refused;
    final closed = expectLater(
      steam.send(friend, 'b'),
      throwsA(isA<PlatformExceptionText>()),
    );
    steam.ready = false;
    await closed;
    expect(steam.history(friend), isEmpty);
  });

  test('the markup of Steam chats is read', () {
    final sticker = steamChatContent(
      '[sticker type="Labor of Love 2023" limit="0"][/sticker]',
    );
    expect(sticker.sticker, 'Labor of Love 2023');
    expect(sticker.text, isEmpty);
    final smile = steamChatContent('hi [emoticon]steamhappy[/emoticon]!');
    expect(smile.text, 'hi \uFFFC!');
    expect(smile.emoticons, ['steamhappy']);
    final live = steamChatContent('hi \u02D0steamhappy\u02D0');
    expect(live.text, 'hi \uFFFC');
    expect(live.emoticons, ['steamhappy']);
    String text(String raw) => steamChatContent(raw).text;
    expect(text(r'\[b] is [b]bold[/b] [me]'), '[b] is bold [me]');
    expect(text('[url=https://a.b/c]https://a.b/c[/url]'), 'https://a.b/c');
    expect(text('[url=https://a.b/c]here[/url]'), 'here (https://a.b/c)');
    expect(text('[lobbyinvite appid="1" lobbyid="2"][/lobbyinvite]'),
        'Game invite');
    expect(text('a\uFFFCb'), 'ab');
  });

  test('stickers are offered only when Aurelia has them', () async {
    final old = await chat('[ "\$2" = --help ] && echo "  send  Send"; '
        '[ "\$2" = history ] && echo "[]"; echo "\$@" >> "${dir.path}/old"');
    expect(await old.extended, isFalse);
    await old.history(friend);
    expect(await File('${dir.path}/old').readAsString(),
        isNot(contains('bbcode')));
    final steam = await chat([
      r'case "$2" in',
      '--help) echo "  stickers  List" ;;',
      'stickers) echo \'{"stickers":["Paw-don me"],'
          '"emoticons":["steamhappy"]}\' ;;',
      'sessions) echo \'[{"steamid":$friend,"last_message":9,'
          '"last_view":1,"unread":2}]\' ;;',
      'esac',
    ].join('\n'));
    expect(await steam.extended, isTrue);
    expect((await steam.stickers()).stickers, ['Paw-don me']);
    expect(await steam.sessions(3), [(friend: friend, last: 9, unread: true)]);
  });

  test('invites are read and passed to Steam', () {
    final lobby = steamInvite(
      '[lobbyinvite  appid="480" lobbyid="109775241000000001"][/lobbyinvite]',
    );
    expect(lobby, (appid: 480, lobby: '109775241000000001', connect: '', remotePlay: ''));
    expect(
      steamInviteUrl(lobby!, friend),
      'steam://joinlobby/480/109775241000000001/$friend',
    );
    final game = steamInvite(
      r'[gameinvite  appid="480" connect="+connect \"a]b\" /../x"][/gameinvite]',
    );
    expect(game, (appid: 480, lobby: '', connect: '+connect "a]b" /../x', remotePlay: ''));
    expect(
      steamInviteUrl(game!, friend),
      'steam://rungame/480/$friend/%2Bconnect%20%22a%5Db%22%20%2F..%2Fx',
    );
    final remote = steamInvite(
      '[gameinvite  appid="480" remoteplay="clientid=-12&auth=a0&transport='
      'k_EStreamTransportSDR&relay=192.0.2.7:27015"][/gameinvite]',
    );
    expect(
      steamInviteUrl(remote!, friend),
      'steam://remoteplay/connect/$friend?appid=480&clientid=-12&auth=a0'
      '&transport=k_EStreamTransportSDR&relay=192.0.2.7:27015',
    );
    for (final other in [
      '[gameinvite appid="480" remoteplay="x y"][/gameinvite]',
      'hi [lobbyinvite appid="480" lobbyid="1"]',
      '[gameinvite  appid="0" connect="+x"][/gameinvite]',
      '[lobbyinvite appid="480" lobbyid="1/../2"][/lobbyinvite]',
      '[gameinvite appid="480" connect=""][/gameinvite]',
      r'\[lobbyinvite appid="480" lobbyid="1"]',
    ]) {
      expect(steamInvite(other), isNull, reason: other);
    }
  });

  test('the status is the one of Steam, unless friends are left out', () {
    const prefs = r'"FriendStoreLocalPrefs_12"  "{\"ePersonaState\":3,'
        r'\"strNonFriendsAllowedToMsg\":\"\"}"';
    expect(steamStateInConfig('$prefs\n"SignIntoFriends"  "1"', '12'), 3);
    expect(steamStateInConfig('$prefs\n"SignIntoFriends"  "0"', '12'), 0);
    expect(steamStateInConfig(prefs, '1'), 1);
  });
}
