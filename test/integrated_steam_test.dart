import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/steam.dart';

Future<File> _script(String path, String content) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString('#!/bin/bash\nset -e\n$content');
  await Process.run('chmod', ['700', path]);
  return file;
}

void main() {
  test('aurelia list parses games', () {
    final games = parseAureliaList('''
[
  {"app_id": 570, "name": "Dota 2", "playtime_forever_minutes": 42,
   "last_played": 1700000000, "is_installed": true, "is_owned": true},
  {"app_id": 440, "name": "Team Fortress 2", "playtime_forever_minutes": null,
   "last_played": null, "is_installed": false, "is_owned": true}
]
''');
    expect(games.map((game) => game.name), ['Dota 2', 'Team Fortress 2']);
    expect(games.first.appid, 570);
    expect(games.first.playtimeMinutes, 42);
    expect(games.first.lastPlayedAt, 1700000000);
    expect(games.first.cover, contains('/570/'));
    expect(games.first.installed, isTrue);
    expect(games.last.installed, isFalse);
    expect(games.last.playtimeMinutes, 0);
    expect(games.last.lastPlayedAt, isNull);
  });

  test('aurelia info and achievements parse', () {
    final details = parseAureliaDetails(
      570,
      '''
{
  "app_id": 570,
  "name": "Dota 2",
  "description": "A team game.",
  "extended": {"genres": ["Action", "Strategy"]},
  "assets": {
    "hero": "https://cdn.example/hero.jpg",
    "logo": "https://cdn.example/logo.png"
  }
}
''',
      '''
{
  "unlocked": 1,
  "total": 2,
  "achievements": [
    {"achievement_id": "ACH_ONE", "name": "First", "description": "Do it",
     "visible": true, "unlocked": true, "date_unlocked": "2026-12-01",
     "image_url_unlocked": "https://cdn.example/one.png",
     "image_url_locked": "https://cdn.example/one-locked.png"},
    {"achievement_id": "ACH_TWO", "name": "Second", "description": "",
     "visible": false, "unlocked": false, "unlock_time": 0,
     "image_url_unlocked": "https://cdn.example/two.png",
     "image_url_locked": "https://cdn.example/two-locked.png"}
  ]
}
''',
    );
    expect(details.description, 'A team game.');
    expect(details.genres, ['Action', 'Strategy']);
    expect(details.background, 'https://cdn.example/hero.jpg');
    expect(details.logo, 'https://cdn.example/logo.png');
    expect(details.achievementTotal, 2);
    expect(details.achievements, [1, 2]);
    final items = details.achievementItems!;
    expect(items, hasLength(2));
    expect(items.first.unlocked, isTrue);
    expect(items.first.unlockedAt, '2026-12-01');
    expect(items.first.icon, 'https://cdn.example/one.png');
    expect(items.last.hidden, isTrue);
    expect(items.last.description, 'Hidden achievement');
    expect(items.last.icon, 'https://cdn.example/two-locked.png');
  });

  test('aurelia login result parses', () {
    final parsed = parseAureliaLoginResult(
      '{"event":"result","ok":true,"type":"approved",'
      '"account":"player","steam_id":76561198000000011}\n',
    );
    expect(parsed?.id, '76561198000000011');
    expect(parsed?.account, 'player');
    expect(
      parseAureliaLoginResult('{"event":"result","ok":false,"error":"denied"}'),
      isNull,
    );
    expect(
      parseAureliaLoggedInAccount(
        '{"logged_in":true,"account":"player"}\n',
      ),
      'player',
    );
    expect(parseAureliaLoggedInAccount('{"error":"InvalidPassword"}'), isNull);
  });

  test('integrated Steam defaults and opt-out persist', () {
    for (final value in [null, 'false', true, false]) {
      final config = normalizeConfig({
        'startup': {'integratedSteam': value},
      });
      expect(config.startup.integratedSteam, value != false);
      expect(
        normalizeConfig(config.toJson()).startup.integratedSteam,
        value != false,
      );
    }
  });

  test('launch runs aurelia play for the active account', () async {
    final root = await Directory.systemTemp.createTemp('aurelia-play-');
    addTearDown(() => root.delete(recursive: true));
    final argsFile = File('${root.path}/args');
    final envFile = File('${root.path}/env');
    final binary = await _script('${root.path}/bin/aurelia', '''
printf '%s\\n' "\$@" > "${argsFile.path}"
printf '%s\\n' "\$AURELIA_CONFIG_DIR" > "${envFile.path}"
''');
    final configBase = Directory('${root.path}/config');
    await aureliaAccountDir('123', configBase).create(recursive: true);
    final session = File('${root.path}/steam.json');
    await session.writeAsString(
      '{"id":"123","name":"Player","avatar":""}',
    );
    final steam = IntegratedSteam(
      home: Directory('${root.path}/home'),
      sessionFile: session,
      configBase: configBase,
      binaryPath: binary.path,
      launchGrace: const Duration(milliseconds: 80),
    );
    await steam.configure(enabled: true, start: true);
    expect(steam.value.error, isNull);
    expect(await steam.launchGame(570), isTrue);
    expect(
      await argsFile.readAsLines(),
      ['play', '570', '--steam-mode', 'none', '--json'],
    );
    expect(
      await envFile.readAsString(),
      '${aureliaAccountDir('123', configBase).path}\n',
    );
    await steam.configure(enabled: false, start: false);
  }, skip: !Platform.isLinux);

  test('steam cleanup removes caches but keeps games', () async {
    final root = await Directory.systemTemp.createTemp('steam-clean-');
    addTearDown(() => root.delete(recursive: true));
    Future<void> write(String path, String data) async {
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(data);
    }

    await write('config/htmlcache/a', 'x' * 100);
    await write('config/config.vdf', 'keep');
    await write('appcache/b', 'x' * 50);
    await write('logs/c', 'x' * 20);
    await write('steamapps/shadercache/570/d', 'x' * 200);
    await write('steamapps/temp/junk', 'x' * 10);
    await write('steamapps/downloading/part', 'x' * 10);
    await write('steamapps/workshop/temp/w', 'x' * 10);
    await write('steamapps/common/Game/game.bin', 'keep');

    expect(await steamCleanupBytes(root: root), 400);
    final report = await cleanSteamFiles(root: root, checkRunning: false);
    expect(report.freedBytes, 400);
    expect(report.removed, 7);
    expect(await File('${root.path}/steamapps/common/Game/game.bin').exists(), isTrue);
    expect(await File('${root.path}/config/config.vdf').exists(), isTrue);
    expect(await Directory('${root.path}/steamapps/shadercache').exists(), isFalse);
    expect(await Directory('${root.path}/appcache').exists(), isFalse);
  });

  test('steam source choice persists', () {
    final defaults = Config.defaultConfig;
    expect(defaults.startup.steamSource, steamSourceIntegrated);
    expect(defaults.startup.steamPromptDone, isFalse);
    final choice = normalizeConfig({
      'startup': {'steamSource': 'existing', 'steamPromptDone': true},
    });
    expect(choice.startup.steamSource, steamSourceExisting);
    expect(choice.startup.steamPromptDone, isTrue);
    final roundTrip = normalizeConfig(choice.toJson());
    expect(roundTrip.startup.steamSource, steamSourceExisting);
    expect(roundTrip.startup.steamPromptDone, isTrue);
    expect(
      normalizeConfig({'startup': {'steamSource': 'unknown'}})
          .startup
          .steamSource,
      steamSourceIntegrated,
    );
  });

  test('existing Steam is used without downloading', () async {
    final root = await Directory.systemTemp.createTemp('steam-client-');
    addTearDown(() => root.delete(recursive: true));
    final existing = Directory('${root.path}/existing')..createSync();
    await _script(
      '${existing.path}/steam.sh',
      'printf \'%s\\n\' "\$@" > "${root.path}/args"',
    );
    final own = Directory('${root.path}/own');
    final canonicalExisting = existing.resolveSymbolicLinksSync();
    expect(
      findExistingSteamRoot(
        roots: [existing.path],
        ownRoot: own.path,
      ),
      canonicalExisting,
    );
    expect(
      findExistingSteamRoot(roots: [own.path], ownRoot: own.path),
      isNull,
    );
    final client = SteamClient(
      home: own,
      existingRoot: () => canonicalExisting,
      installer: (home, client, progress, cancelled) async {
        throw StateError('should not install');
      },
      processRunning: () => false,
      launchGrace: const Duration(milliseconds: 80),
      watchGames: false,
    );
    await client.configure(enabled: true, source: steamSourceExisting);
    expect(client.value.error, isNull);
    expect(await own.exists(), isFalse);
    expect(await client.launchGame(570, source: steamSourceExisting), isTrue);
    expect(await File('${root.path}/args').readAsLines(), [
      '-silent',
      '-nofriendsui',
      '-nochatui',
      '-no-dwrite',
      '-nobigpicture',
      '-nocrashmonitor',
      '-noshaders',
      '-no-shared-textures',
      '-disablehighdpi',
      '-single_core',
      '-disable-winh264',
      '-cef-disable-breakpad',
      '-cef-force-occlusion',
      '-cef-disable-site-isolation',
      '-cef-disable-gpu',
      '-cef-disable-gpu-compositing',
      '-applaunch',
      '570',
    ]);
    await client.configure(enabled: false, source: steamSourceExisting);
  }, skip: !Platform.isLinux);

  test('forwards Proton overlay requests', () async {
    final root = await Directory.systemTemp.createTemp('steam-overlay-');
    addTearDown(() => root.delete(recursive: true));
    await _script('${root.path}/steam.sh', r'''
case "$WINEDEBUG" in
  *trace+steamclient*) ;;
  *) exit 1 ;;
esac
test "$STEAM_RUNTIME_LOGGER" = 0
prefix='00d4:trace:steamclient:winISteamFriends_SteamFriends017_'
echo "${prefix}GetFriendCount" >&2
echo "${prefix}ActivateGameOverlayToUserExtra" >&2
printf '%s' "${prefix}ActivateGame" >&2
echo 'OverlayToUser 0000000000AF3C20' >&2
echo "${prefix}ActivateGameOverlayInviteDialog 0000000000AF3C20"
''');
    final client = SteamClient(
      existingRoot: () => root.path,
      processRunning: () => false,
      stateDir: Directory('${root.path}/state'),
      watchGames: false,
    );
    addTearDown(client.dispose);
    var requests = 0;
    final subscription = client.overlayRequests.listen((_) => requests++);
    addTearDown(subscription.cancel);
    await client.launchGame(480, source: steamSourceExisting);
    await pumpEventQueue();
    expect(requests, 2);
  }, skip: !Platform.isLinux ||
      (Platform.environment['DISPLAY'] ?? '').isEmpty ||
      !const ['', '0'].contains(Platform.environment['PROTON_LOG'] ?? ''));

  test('restarts open Steam silently with overlay off', () async {
    final root = await Directory.systemTemp.createTemp('steam-restart-');
    addTearDown(() => root.delete(recursive: true));
    final existing = Directory('${root.path}/existing')..createSync();
    final log = File('${root.path}/log');
    final stopped = File('${root.path}/stopped');
    await _script('${existing.path}/steam.sh', '''
printf '%s\\n' "\$*" >> "${log.path}"
printf '%s\\n' "\${MILLENNIUM_RUNTIME_PATH_X64:-}" > "${root.path}/millennium-env"
case "\$*" in
  *-shutdown*) touch "${stopped.path}" ;;
  *)
    rm -f "${stopped.path}"
    while [ ! -f "${stopped.path}" ]; do sleep 0.05; done
    ;;
esac
''');
    final local = File('${existing.path}/userdata/123/config/localconfig.vdf');
    await local.parent.create(recursive: true);
    await local.writeAsString('"UserLocalConfigStore"\n{\n}\n');
    final shared = File(
      '${existing.path}/userdata/123/7/remote/sharedconfig.vdf',
    );
    await shared.parent.create(recursive: true);
    await shared.writeAsString('"UserRoamingConfigStore"\n'
        '{\n'
        '\t"DisableAllToasts"\t\t"0"\n'
        '}\n');
    final client = SteamClient(
      home: Directory('${root.path}/own'),
      existingRoot: () => existing.resolveSymbolicLinksSync(),
      installer: (home, client, progress, cancelled) async {
        throw StateError('should not install');
      },
      processRunning: () => !stopped.existsSync(),
      gameProcessRunning: ({int? appid}) => false,
      stateDir: Directory('${root.path}/state'),
      launchGrace: const Duration(milliseconds: 80),
      watchGames: false,
    );
    expect(await client.launchGame(570, source: steamSourceExisting), isTrue);
    expect(
      (await File('${root.path}/millennium-env').readAsString()).trim(),
      '/nonexistent/tintcade-millennium',
    );
    final lines = await log.readAsLines();
    expect(lines.first, '-shutdown');
    expect(lines.last.split(' '), [
      '-silent',
      '-nofriendsui',
      '-nochatui',
      '-no-dwrite',
      '-nobigpicture',
      '-nocrashmonitor',
      '-noshaders',
      '-no-shared-textures',
      '-disablehighdpi',
      '-single_core',
      '-disable-winh264',
      '-cef-disable-breakpad',
      '-cef-force-occlusion',
      '-cef-disable-site-isolation',
      '-cef-disable-gpu',
      '-cef-disable-gpu-compositing',
      '-applaunch',
      '570',
    ]);
    expect(
      readVdfValueText(
        await local.readAsString(),
        [
          'UserLocalConfigStore',
          'apps',
          '570',
          'OverlayAppEnable',
        ],
      ),
      '0',
    );
    for (final key in ['DisableAllToasts', 'DisableToastsInGame']) {
      expect(
        readVdfValueText(await shared.readAsString(), [
          'UserRoamingConfigStore',
          key,
        ]),
        '1',
      );
    }
    expect(
      readVdfValueText(await shared.readAsString(), [
        'UserRoamingConfigStore',
        'PlaySoundOnToast',
      ]),
      '0',
    );
    for (final key in [
      'LibraryLowPerfMode',
      'LibraryLowBandwidthMode',
      'LibraryDisableCommunityContent',
    ]) {
      expect(
        readVdfValueText(await local.readAsString(), [
          'UserLocalConfigStore',
          key,
        ]),
        '1',
      );
    }
    await client.configure(enabled: false, source: steamSourceExisting);
    final restored = await shared.readAsString();
    final restoredLocal = await local.readAsString();
    for (final key in [
      'LibraryLowPerfMode',
      'LibraryLowBandwidthMode',
      'LibraryDisableCommunityContent',
    ]) {
      expect(
        readVdfValueText(restoredLocal, ['UserLocalConfigStore', key]),
        isNull,
      );
    }
    expect(
      readVdfValueText(restoredLocal, [
        'UserLocalConfigStore',
        'Software',
        'Valve',
        'Steam',
        'SmallMode',
      ]),
      isNull,
    );
    expect(
      readVdfValueText(restored, [
        'UserRoamingConfigStore',
        'DisableAllToasts',
      ]),
      '0',
    );
    expect(
      readVdfValueText(restored, [
        'UserRoamingConfigStore',
        'DisableToastsInGame',
      ]),
      isNull,
    );
    expect(
      readVdfValueText(restored, [
        'UserRoamingConfigStore',
        'PlaySoundOnToast',
      ]),
      isNull,
    );
  }, skip: !Platform.isLinux);

  test('vdf editor updates, inserts, and removes entries', () {
    const mapping = [
      'InstallConfigStore',
      'Software',
      'Valve',
      'Steam',
      'CompatToolMapping',
    ];
    const sample = '"InstallConfigStore"\n'
        '{\n'
        '\t"Software"\n'
        '\t{\n'
        '\t\t"Valve"\n'
        '\t\t{\n'
        '\t\t\t"Steam"\n'
        '\t\t\t{\n'
        '\t\t\t\t"CompatToolMapping"\n'
        '\t\t\t\t{\n'
        '\t\t\t\t\t"570"\n'
        '\t\t\t\t\t{\n'
        '\t\t\t\t\t\t"name"\t\t"proton_9"\n'
        '\t\t\t\t\t\t"config"\t\t""\n'
        '\t\t\t\t\t\t"priority"\t\t"250"\n'
        '\t\t\t\t\t}\n'
        '\t\t\t\t}\n'
        '\t\t\t}\n'
        '\t\t}\n'
        '\t}\n'
        '}\n';
    expect(
      readVdfValueText(sample, [...mapping, '570', 'name']),
      'proton_9',
    );
    final updated = setVdfValueText(
      sample,
      [...mapping, '570', 'name'],
      'proton_11',
    );
    expect(
      readVdfValueText(updated, [...mapping, '570', 'name']),
      'proton_11',
    );
    expect(
      readVdfValueText(updated, [...mapping, '570', 'priority']),
      '250',
    );
    final removed = removeVdfBlockText(updated, [...mapping, '570']);
    expect(readVdfValueText(removed, [...mapping, '570', 'name']), isNull);
    final inserted = setVdfValueText(
      removed,
      [...mapping, '440', 'name'],
      'proton_experimental',
    );
    expect(
      readVdfValueText(inserted, [...mapping, '440', 'name']),
      'proton_experimental',
    );
    const noMapping = '"InstallConfigStore"\n'
        '{\n'
        '\t"Software"\n'
        '\t{\n'
        '\t\t"Valve"\n'
        '\t\t{\n'
        '\t\t\t"Steam"\n'
        '\t\t\t{\n'
        '\t\t\t}\n'
        '\t\t}\n'
        '\t}\n'
        '}\n';
    final created = setVdfValueText(
      noMapping,
      [...mapping, '570', 'name'],
      'proton_9',
    );
    expect(
      readVdfValueText(created, [...mapping, '570', 'name']),
      'proton_9',
    );
    final recreated = removeVdfBlockText(sample, [...mapping, '570']);
    expect(
      readVdfValueText(recreated, [...mapping, '570', 'config']),
      isNull,
    );
  });

  test('steam launch settings read and save', () async {
    final root = await Directory.systemTemp.createTemp('steam-settings-');
    addTearDown(() => root.delete(recursive: true));
    final configFile = File('${root.path}/config/config.vdf');
    await configFile.parent.create(recursive: true);
    await configFile.writeAsString('"InstallConfigStore"\n'
        '{\n'
        '\t"Software"\n'
        '\t{\n'
        '\t\t"Valve"\n'
        '\t\t{\n'
        '\t\t\t"Steam"\n'
        '\t\t\t{\n'
        '\t\t\t\t"CompatToolMapping"\n'
        '\t\t\t\t{\n'
        '\t\t\t\t\t"570"\n'
        '\t\t\t\t\t{\n'
        '\t\t\t\t\t\t"name"\t\t"proton_9"\n'
        '\t\t\t\t\t\t"config"\t\t""\n'
        '\t\t\t\t\t\t"priority"\t\t"250"\n'
        '\t\t\t\t\t}\n'
        '\t\t\t\t}\n'
        '\t\t\t}\n'
        '\t\t}\n'
        '\t}\n'
        '}\n');
    final local =
        File('${root.path}/userdata/123/config/localconfig.vdf');
    await local.parent.create(recursive: true);
    await local.writeAsString('"UserLocalConfigStore"\n'
        '{\n'
        '\t"Software"\n'
        '\t{\n'
        '\t\t"Valve"\n'
        '\t\t{\n'
        '\t\t\t"Steam"\n'
        '\t\t\t{\n'
        '\t\t\t\t"apps"\n'
        '\t\t\t\t{\n'
        '\t\t\t\t\t"570"\n'
        '\t\t\t\t\t{\n'
        '\t\t\t\t\t\t"LaunchOptions"\t\t"old option"\n'
        '\t\t\t\t\t\t"KeepMe"\t\t"yes"\n'
        '\t\t\t\t\t}\n'
        '\t\t\t\t}\n'
        '\t\t\t}\n'
        '\t\t}\n'
        '\t}\n'
        '}\n');
    final read = await readSteamGameLaunchSettings(570, root: root.path);
    expect(read.proton, 'proton_9');
    expect(read.launchOptions, 'old option');
    await saveSteamGameLaunchSettings(
      570,
      root: root.path,
      proton: 'proton_experimental',
      launchOptions: 'MANGOHUD=1 %command% --x "y"',
      checkRunning: false,
    );
    final saved = await readSteamGameLaunchSettings(570, root: root.path);
    expect(saved.proton, 'proton_experimental');
    expect(saved.launchOptions, 'MANGOHUD=1 %command% --x "y"');
    expect(
      readVdfValueText(
        await local.readAsString(),
        [
          'UserLocalConfigStore',
          'Software',
          'Valve',
          'Steam',
          'apps',
          '570',
          'KeepMe',
        ],
      ),
      'yes',
    );
    await saveSteamGameLaunchSettings(
      440,
      root: root.path,
      proton: 'proton_11',
      launchOptions: 'gamemode %command%',
      checkRunning: false,
    );
    final added = await readSteamGameLaunchSettings(440, root: root.path);
    expect(added.proton, 'proton_11');
    expect(added.launchOptions, 'gamemode %command%');
    await saveSteamGameLaunchSettings(
      570,
      root: root.path,
      proton: null,
      launchOptions: '',
      checkRunning: false,
    );
    final cleared = await readSteamGameLaunchSettings(570, root: root.path);
    expect(cleared.proton, isNull);
    expect(cleared.launchOptions, '');
  });

  test('scans proton tools', () async {
    final root = await Directory.systemTemp.createTemp('steam-proton-');
    addTearDown(() => root.delete(recursive: true));
    await _script('${root.path}/steamapps/common/Proton 11.0/proton', 'exit 0');
    await _script(
      '${root.path}/steamapps/common/Proton - Experimental/proton',
      'exit 0',
    );
    final toolDir = Directory('${root.path}/compatibilitytools.d/GE-Proton11-17');
    await toolDir.create(recursive: true);
    await File('${toolDir.path}/compatibilitytool.vdf').writeAsString('''
"compatibilitytools"
{
  "compat_tools"
  {
    "GE-Proton11-17"
    {
      "install_path" "."
      "display_name" "GE-Proton11-17"
    }
  }
}
''');
    final tools = scanSteamProtonTools(root.path);
    final names = [for (final tool in tools) tool.name];
    expect(names, contains('proton_11'));
    expect(names, contains('proton_experimental'));
    expect(names, contains('GE-Proton11-17'));
    final ge = tools.firstWhere((tool) => tool.name == 'GE-Proton11-17');
    expect(ge.displayName, 'GE-Proton11-17');
  });

  test('integrated Steam installs and cleans its own files', () async {
    final root = await Directory.systemTemp.createTemp('steam-own-');
    addTearDown(() => root.delete(recursive: true));
    final own = Directory('${root.path}/own');
    var installed = false;
    final client = SteamClient(
      home: own,
      existingRoot: () => null,
      installer: (home, client, progress, cancelled) async {
        installed = true;
        await home.create(recursive: true);
        progress(0.5);
        await _script('${home.path}/steam.sh', 'exit 0');
        final cache = File('${home.path}/config/htmlcache/cache');
        await cache.parent.create(recursive: true);
        await cache.writeAsString('x' * 20);
        final game = File('${home.path}/steamapps/common/Game/data');
        await game.parent.create(recursive: true);
        await game.writeAsString('keep');
        progress(1);
      },
      processRunning: () => false,
      watchGames: false,
    );
    await client.configure(enabled: true, source: steamSourceIntegrated);
    expect(installed, isTrue);
    expect(client.value.error, isNull);
    expect(await File('${own.path}/steam.sh').exists(), isTrue);
    expect(await Directory('${own.path}/config/htmlcache').exists(), isFalse);
    expect(
      await File('${own.path}/steamapps/common/Game/data').exists(),
      isTrue,
    );
    installed = false;
    final log = File('${own.path}/logs/a.log');
    await log.parent.create(recursive: true);
    await log.writeAsString('log');
    await client.configure(enabled: false, source: steamSourceIntegrated);
    await client.configure(enabled: true, source: steamSourceIntegrated);
    expect(installed, isFalse);
    expect(await Directory('${own.path}/logs').exists(), isFalse);
    await client.configure(enabled: false, source: steamSourceIntegrated);
  });

  test('steam package extracts bootstrap', () async {
    final root = await Directory.systemTemp.createTemp('steam-package-');
    addTearDown(() => root.delete(recursive: true));
    final source = Directory('${root.path}/bootstrap');
    await _script('${source.path}/steam.sh', 'exit 0');
    await File('${source.path}/ubuntu12_32/steam').create(recursive: true);
    final bootstrapTar = File(
      '${root.path}/bootstraplinux_ubuntu12_32.tar.xz',
    );
    final bootstrapRun = await Process.run('tar', [
      '-cJf',
      bootstrapTar.path,
      '-C',
      source.path,
      '.',
    ]);
    expect(bootstrapRun.exitCode, 0, reason: '${bootstrapRun.stderr}');
    final dataRoot = Directory('${root.path}/data/usr/lib/steam')
      ..createSync(recursive: true);
    await bootstrapTar.copy(
      '${dataRoot.path}/bootstraplinux_ubuntu12_32.tar.xz',
    );
    final staging = Directory('${root.path}/staging')..createSync();
    final dataTar = File('${staging.path}/data.tar.xz');
    final dataRun = await Process.run('tar', [
      '-cJf',
      dataTar.path,
      '-C',
      Directory('${root.path}/data').path,
      'usr',
    ]);
    expect(dataRun.exitCode, 0, reason: '${dataRun.stderr}');
    final deb = File('${root.path}/steam.deb');
    final ar = await Process.run(
      'ar',
      ['rc', deb.path, 'data.tar.xz'],
      workingDirectory: staging.path,
    );
    expect(ar.exitCode, 0, reason: '${ar.stderr}');
    final home = Directory('${root.path}/home');
    await extractSteamPackage(deb, home);
    expect(await File('${home.path}/steam.sh').exists(), isTrue);
    expect(await File('${home.path}/ubuntu12_32/steam').exists(), isTrue);
  }, skip: !Platform.isLinux);

  test('launch reports aurelia errors', () async {
    final root = await Directory.systemTemp.createTemp('aurelia-fail-');
    addTearDown(() => root.delete(recursive: true));
    final binary = await _script('${root.path}/bin/aurelia', '''
echo '{"error":"Login required","type":"auth_required"}' >&2
exit 3
''');
    final configBase = Directory('${root.path}/config');
    await aureliaAccountDir('123', configBase).create(recursive: true);
    final session = File('${root.path}/steam.json');
    await session.writeAsString('{"id":"123","name":"Player"}');
    final steam = IntegratedSteam(
      home: Directory('${root.path}/home'),
      sessionFile: session,
      configBase: configBase,
      binaryPath: binary.path,
      launchGrace: const Duration(milliseconds: 80),
    );
    await steam.configure(enabled: true, start: true);
    await expectLater(
      steam.launchGame(570),
      throwsA(predicate((error) => error.toString().contains('Login required'))),
    );
    await steam.configure(enabled: false, start: false);
  }, skip: !Platform.isLinux);
}
