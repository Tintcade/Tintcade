import 'dart:convert';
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

Future<void> _waitFor(File file) async {
  for (var i = 0; i < 100 && !await file.exists(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  test('titles of Steam notices come in the language of Steam', () async {
    final root = await Directory.systemTemp.createTemp('tintcade-test-');
    addTearDown(() => root.delete(recursive: true));
    Future<void> write(String path, String text) async {
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    final registry = File('${root.path}/registry.vdf');
    expect(
      await steamNoticeTitles(root.path, registry: registry),
      ['Steam - News', 'Support Message'],
    );
    await write('registry.vdf', '"language"\t\t"turkish"\n');
    await write(
      'public/steamui_turkish.txt',
      '\ufeff"Steam_UpdateNews_Title"\t"Steam - Haberler"\r\n'
          '"Steam_UpdateNewsMultiple_Title"\t"Steam - Haberler (%item%)"\r\n',
    );
    await write(
      'steamui/localization/steamui_turkish-json.js',
      r'{"A":"b","SteamUI_Dialog_SupportMessage_Title":"Destek Mesaj\u0131","C":"\xD6"}',
    );
    expect(await steamNoticeTitles(root.path, registry: registry), [
      'Steam - News',
      'Support Message',
      'Steam - Haberler',
      'Destek Mesajı',
    ]);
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
    expect(defaults.startup.steamWebHelperOff, isTrue);
    expect(defaults.startup.steamAutoStart, isTrue);
    // Settings saved before there was a choice.
    expect(normalizeConfig({'startup': {}}).startup.steamAutoStart, isTrue);
    expect(
      normalizeConfig(normalizeConfig({'startup': {'steamAutoStart': false}}).toJson())
          .startup
          .steamAutoStart,
      isFalse,
    );
    final choice = normalizeConfig({
      'startup': {'steamSource': 'existing', 'steamPromptDone': true, 'steamWebHelperOff': true},
    });
    expect(choice.startup.steamSource, steamSourceExisting);
    expect(choice.startup.steamPromptDone, isTrue);
    final roundTrip = normalizeConfig(choice.toJson());
    expect(roundTrip.startup.steamSource, steamSourceExisting);
    expect(roundTrip.startup.steamPromptDone, isTrue);
    expect(roundTrip.startup.steamWebHelperOff, isTrue);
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
      'printf \'%s\\n\' "\$@" > "${root.path}/tmp"\n'
      'mv "${root.path}/tmp" "${root.path}/args"',
    );
    final local = File('${existing.path}/userdata/123/config/localconfig.vdf');
    await local.parent.create(recursive: true);
    await local.writeAsString('"UserLocalConfigStore"\n{\n}\n');
    final manifest = File('${existing.path}/steamapps/appmanifest_730.acf');
    await manifest.parent.create();
    await manifest.writeAsString('"AppState"\n{\n\t"appid"\t\t"730"\n'
        '\t"name"\t\t"Other"\n\t"installdir"\t\t"other"\n'
        '\t"StateFlags"\t\t"4"\n}\n');
    await Directory('${existing.path}/steamapps/common/other')
        .create(recursive: true);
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
      stateDir: Directory('${root.path}/state'),
    );
    await client.configure(enabled: true, source: steamSourceExisting);
    expect(client.value.error, isNull);
    expect(await own.exists(), isFalse);
    expect(await client.launchGame(570, source: steamSourceExisting), isTrue);
    await _waitFor(File('${root.path}/args'));
    for (final appid in ['570', '730']) {
      expect(
        readVdfValueText(await local.readAsString(), [
          'UserLocalConfigStore',
          'apps',
          appid,
          'OverlayAppEnable',
        ]),
        '0',
      );
    }
    final args = await File('${root.path}/args').readAsLines();
    // How Tintcade talks to it later; the port differs every time.
    final port = args.indexOf('-devtools-port');
    expect(args[port - 1], '-cef-enable-debugging');
    expect(int.parse(args[port + 1]), greaterThan(1023));
    args.removeRange(port - 1, port + 2);
    expect(args, [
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
      'steam://rungameid/570',
    ]);
    await client.configure(enabled: false, source: steamSourceExisting);
  }, skip: !Platform.isLinux);

  test('open Steam is handed the game and never closed', () async {
    final root = await Directory.systemTemp.createTemp('steam-open-');
    addTearDown(() => root.delete(recursive: true));
    final log = File('${root.path}/log');
    await _script('${root.path}/steam.sh', 'echo "\$*" >> "${log.path}"');
    final local = File('${root.path}/userdata/123/config/localconfig.vdf');
    await local.parent.create(recursive: true);
    const settings = '"UserLocalConfigStore"\n{\n}\n';
    await local.writeAsString(settings);
    final client = SteamClient(
      existingRoot: () => root.path,
      processRunning: () => true,
      stateDir: Directory('${root.path}/state'),
    );
    addTearDown(client.dispose);
    await client.configure(enabled: true, source: steamSourceExisting);
    await client.launchGame(570, source: steamSourceExisting);
    await _waitFor(log);
    await client.configure(enabled: false, source: steamSourceExisting);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await log.readAsLines(), ['steam://rungameid/570']);
    // Steam owns this file while it is running.
    expect(await local.readAsString(), settings);
  }, skip: !Platform.isLinux);

  test('settings from an old session are put back once Steam is closed',
      () async {
    final root = await Directory.systemTemp.createTemp('steam-restore-');
    addTearDown(() => root.delete(recursive: true));
    final shared = File('${root.path}/sharedconfig.vdf');
    await shared.writeAsString('"UserRoamingConfigStore"\n'
        '{\n\t"DisableAllToasts"\t\t"1"\n}\n');
    final backup = File('${root.path}/state/steam-session-toasts.json');
    await backup.parent.create();
    await backup.writeAsString(jsonEncode({
      'toasts': {
        shared.path: {'DisableAllToasts': '0'},
      },
    }));
    var running = true;
    final client = SteamClient(
      existingRoot: () => root.path,
      processRunning: () => running,
      stateDir: Directory('${root.path}/state'),
    );
    addTearDown(client.dispose);
    await client.configure(enabled: true, source: steamSourceExisting);
    expect(await backup.exists(), isTrue);
    running = false;
    await client.configure(enabled: false, source: steamSourceExisting);
    expect(await backup.exists(), isFalse);
    expect(
      readVdfValueText(await shared.readAsString(), [
        'UserRoamingConfigStore',
        'DisableAllToasts',
      ]),
      '0',
    );
  }, skip: !Platform.isLinux);

  test('Steam restarts once, after the running game', () async {
    final root = await Directory.systemTemp.createTemp('steam-restart-');
    addTearDown(() => root.delete(recursive: true));
    final open = File('${root.path}/open');
    final log = File('${root.path}/log');
    final script = File('${root.path}/steam.sh');
    await script.writeAsString('#!/bin/sh\n'
        'echo "\$1" >> "${log.path}"\n'
        'if [ "\$1" = -shutdown ]; then rm "${open.path}"; '
        'else touch "${open.path}"; fi\n');
    await Process.run('chmod', ['755', script.path]);
    var game = false;
    var waited = 0;
    final client = SteamClient(
      existingRoot: () => root.path,
      processRunning: open.existsSync,
      gameRunning: () => game,
      stateDir: Directory('${root.path}/state'),
    );
    addTearDown(client.dispose);
    Future<void> restart() => client.restart(
          source: steamSourceExisting,
          onWaiting: () async => waited++,
          poll: const Duration(milliseconds: 20),
        );

    await restart();
    expect(await log.exists(), isFalse, reason: 'a closed Steam stays closed');

    await open.create();
    game = true;
    final first = restart();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final second = restart();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await log.exists(), isFalse);
    expect(waited, 2);
    game = false;
    await Future.wait([first, second]);
    await _waitFor(open);
    expect(await log.readAsLines(), ['-shutdown', '-silent']);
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

  test('integrated Steam installs and leaves its files alone', () async {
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
    );
    await client.configure(enabled: true, source: steamSourceIntegrated);
    expect(installed, isTrue);
    expect(client.value.error, isNull);
    expect(await File('${own.path}/steam.sh').exists(), isTrue);
    expect(await Directory('${own.path}/config/htmlcache').exists(), isTrue);
    expect(
      await File('${own.path}/steamapps/common/Game/data').exists(),
      isTrue,
    );
    installed = false;
    // A download that was only paused.
    final part = File('${own.path}/steamapps/downloading/570/data');
    await part.parent.create(recursive: true);
    await part.writeAsString('half');
    await client.configure(enabled: false, source: steamSourceIntegrated);
    await client.configure(enabled: true, source: steamSourceIntegrated);
    expect(installed, isFalse);
    expect(await part.readAsString(), 'half');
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
