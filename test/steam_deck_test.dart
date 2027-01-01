import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/game_mode_start.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/steam_deck.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('deck'));
  tearDown(() {
    steamSession = false;
    configDirForTests = null;
    home.deleteSync(recursive: true);
  });

  void write(String path, String text) =>
      File('${home.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync('$text\n');

  test('Game Mode is known', () {
    expect(inGameMode({'SteamGamepadUI': '1'}), isTrue);
    expect(inGameMode({'XDG_CURRENT_DESKTOP': 'gamescope'}), isTrue);
    expect(inGameMode({'XDG_CURRENT_DESKTOP': 'KDE'}), isFalse);
  });

  test('the battery, Wi-Fi, dock and card are read', () {
    write('power_supply/ACAD/type', 'Mains');
    write('power_supply/pad/type', 'Battery');
    write('power_supply/pad/scope', 'Device');
    write('power_supply/pad/capacity', '5');
    write('power_supply/BAT1/type', 'Battery');
    write('power_supply/BAT1/capacity', '73');
    write('power_supply/BAT1/status', 'Discharging');
    write('net/wlan0/operstate', 'up');
    Directory('${home.path}/net/wlan0/wireless').createSync();
    write('drm/card0-eDP-1/status', 'connected');
    write('drm/card0-eDP-1/enabled', 'enabled');
    write('self/mountinfo',
        r'36 35 179:1 / /run/media/deck/My\040card rw - ext4 /dev/mmcblk0p1 rw');
    var now = readDevice(sys: home.path, proc: home.path);
    expect((now.battery, now.charging, now.wifi, now.docked),
        (73, false, true, false));
    expect(now.cards, ['/run/media/deck/My card']);
    write('drm/card0-DP-1/status', 'connected');
    write('drm/card0-DP-1/enabled', 'enabled');
    now = readDevice(sys: home.path, proc: home.path);
    expect(now.docked, isTrue);
  });

  test('a computer without any of it', () {
    final now = readDevice(sys: '${home.path}/no', proc: '${home.path}/no');
    expect((now.battery, now.wifi, now.docked, now.cards.length),
        (null, null, false, 0));
  });

  test('Game Mode keeps the Steam it runs in', () async {
    configDirForTests = home;
    final own = Config.defaultConfig;
    expect(own.startup.steamWebHelperOff, isTrue);
    await saveConfig(own);
    steamSession = true;
    final there = await loadConfig();
    expect(there.startup.steamWebHelperOff, isFalse);
    expect(there.startup.steamSource, 'existing');
    await saveConfig(there.copyWith(bigArt: true));
    steamSession = false;
    final back = await loadConfig();
    expect(back.bigArt, isTrue);
    expect(back.startup.steamWebHelperOff, isTrue);
    expect(back.startup.steamSource, own.startup.steamSource);
  });

  test('the start script is sound', () async {
    final script = gameModeScript(3000000000);
    expect(script, contains('steam://rungameid/12884901888033554432'));
    expect(script, contains(r'AppId=3000000000( |$)'));
    write('start.sh', script);
    final checked =
        await Process.run('sh', ['-n', '${home.path}/start.sh']);
    expect(checked.exitCode, 0, reason: '${checked.stderr}');
    expect(gameModeUnit('/a b/start.sh'), contains('/bin/sh "/a b/start.sh"'));
  });
}
