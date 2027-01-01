import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/steam_deck.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('deck'));
  tearDown(() {
    steamSession = false;
    ownSession = false;
    onSteamOs = false;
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

  test('SteamOS is known', () {
    expect(isSteamOs('NAME="SteamOS"\nID=steamos\nID_LIKE=arch'), isTrue);
    expect(isSteamOs('NAME="CachyOS"\nID=cachyos\nID_LIKE=arch'), isFalse);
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

  test('its own session is not the one of Steam', () async {
    final env = {
      'TINTCADE_SESSION': '1',
      'SteamGamepadUI': '1',
      'XDG_CURRENT_DESKTOP': 'gamescope',
    };
    expect(inOwnSession(env), isTrue);
    expect(inGameMode(env), isFalse);
    configDirForTests = home;
    await saveConfig(Config.defaultConfig);
    onSteamOs = true;
    expect((await loadConfig()).startup.steamWebHelperOff, isFalse);
    ownSession = true;
    final there = await loadConfig();
    expect(there.startup.steamWebHelperOff, isTrue);
    expect(there.startup.steamSource, 'existing');
  });

  group('the Game Mode script', () {
    late File script;
    late Map<String, String> env;

    Future<String> run(String what) async {
      final result = await Process.run(
        script.path,
        [what],
        environment: env,
        includeParentEnvironment: false,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return '${result.stdout}'.trim();
    }

    void program(String path, String text) {
      write(path, '#!/bin/sh\n$text\n');
      Process.runSync('chmod', ['755', '${home.path}/$path']);
    }

    setUp(() {
      program('bin/systemctl', 'echo "\$*" >> "\$HOME/systemctl.log"');
      program('steam-launcher', 'echo steam');
      program('app/tintcade',
          'touch "\$XDG_RUNTIME_DIR/tintcade-shown"; echo "tintcade \$TINTCADE_SESSION"');
      for (final folder in ['run', 'Desktop']) {
        Directory('${home.path}/$folder').createSync();
      }
      script = File('packaging/linux/game-mode.sh')
          .copySync('${home.path}/app/game-mode.sh');
      env = {
        'HOME': home.path,
        'PATH': '${home.path}/bin:/usr/bin:/bin',
        'XDG_RUNTIME_DIR': '${home.path}/run',
        'TINTCADE_STEAM_LAUNCHER': '${home.path}/steam-launcher',
        'TINTCADE_SHOWN_WITHIN': '.3',
      };
    });

    test('turns on and off', () async {
      const part = '.config/systemd/user/steam-launcher.service.d/tintcade.conf';
      final icon = File('${home.path}/Desktop/Return to Tintcade.desktop');
      expect(await run('state'), 'off');
      await run('on');
      expect(await run('state'), 'on');
      expect(File('${home.path}/$part').readAsStringSync(),
          contains('${home.path}/app/game-mode.sh'));
      expect(icon.existsSync(), isTrue);
      await run('off');
      expect(await run('state'), 'off');
      expect(icon.existsSync(), isFalse);
      expect(File('${home.path}/$part').parent.existsSync(), isFalse);
    });

    test('goes to the desktop on old and new SteamOS', () async {
      program('bin/steamos-session-select', 'echo "old \$*"');
      program('bin/steamosctl', 'echo unrecognized >&2; exit 2');
      expect(await run('desktop'), 'old plasma');
      program('bin/steamosctl', 'echo "\$*" > "\$HOME/asked"');
      expect(await run('desktop'), '');
      expect(File('${home.path}/asked').readAsStringSync().trim(),
          'switch-to-desktop-mode');
    });

    test('opens Steam when asked to', () async {
      expect(await run('run'), 'tintcade 1');
      await run('steam');
      expect(await run('run'), 'steam');
    });

    test('opens Steam when Tintcade shows nothing', () async {
      program('app/tintcade', 'exec sleep 30');
      final stuck = await Process.start(script.path, ['run'],
          environment: env, includeParentEnvironment: false);
      expect(await stuck.exitCode.timeout(const Duration(seconds: 5)), isNot(0));
      expect(await run('run'), 'steam');
    });

    test('opens Steam when Tintcade is gone or keeps ending', () async {
      for (var start = 0; start < 3; start++) {
        expect(await run('run'), 'tintcade 1');
      }
      expect(await run('run'), 'steam');
      File('${home.path}/run/tintcade-wants-steam').deleteSync();
      expect(await run('run'), 'tintcade 1');
      File('${home.path}/app/tintcade').deleteSync();
      expect(await run('run'), 'steam');
    });
  });
}
