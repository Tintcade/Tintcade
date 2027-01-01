import 'dart:io';

import 'paths.dart';
import 'platform.dart' show PlatformExceptionText;
import 'steam.dart';

const _unit = 'tintcade-game-mode.service';

Directory get _units {
  final env = Platform.environment;
  final config = env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config';
  return Directory('$config/systemd/user');
}

File get _script => File('${configDir().path}/game-mode.sh');

String gameModeUnit(String script) => '''
[Unit]
Description=Opens Tintcade in Game Mode
After=steam-launcher.service
PartOf=graphical-session.target

[Service]
ExecStart=/bin/sh "$script"
EnvironmentFile=-%t/gamescope-environment

[Install]
WantedBy=gamescope-session.target
''';

String gameModeScript(int shortcut) {
  final game = (BigInt.from(shortcut) << 32) | BigInt.from(0x02000000);
  return '''
#!/bin/sh
runs() { pgrep -f "SteamLaunch AppId=$shortcut( |\$)" >/dev/null; }
waited=0
until pgrep -x steamwebhelper >/dev/null; do
  sleep 1
  waited=\$((waited + 1))
  [ "\$waited" -lt 120 ] || exit 0
done
sleep 5
for try in 1 2 3 4 5 6; do
  runs && exit 0
  steam "steam://rungameid/$game" >/dev/null 2>&1 &
  for second in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    runs && exit 0
  done
done
''';
}

Future<SteamShortcut?> tintcadeShortcut() async {
  final root = await currentSteamRoot();
  if (root == null) return null;
  final own = Platform.environment['APPIMAGE'] ?? Platform.resolvedExecutable;
  return readSteamShortcuts(root)
      .where((one) =>
          one.executable.contains(own) ||
          one.executable.contains('tintcade') ||
          one.name == 'Tintcade')
      .firstOrNull;
}

Future<void> addToSteam() async {
  final env = Platform.environment;
  final data = env['XDG_DATA_HOME'] ?? '${env['HOME']}/.local/share';
  final entry = File('$data/applications/dev.noxygalaxy.tintcade.desktop');
  final target = entry.existsSync()
      ? entry.path
      : env['APPIMAGE'] ?? Platform.resolvedExecutable;
  await File('/tmp/addnonsteamgamefile').create();
  try {
    await Process.start(
      'steam',
      ['steam://addnonsteamgame/${Uri.encodeComponent(target)}'],
      mode: ProcessStartMode.detached,
    );
  } on ProcessException {
    throw PlatformExceptionText('Steam was not found.');
  }
  for (var waited = 0; waited < 30; waited++) {
    await Future<void>.delayed(const Duration(seconds: 1));
    if (await tintcadeShortcut() != null) return;
  }
  throw PlatformExceptionText('Steam did not add Tintcade. Try again.');
}

Future<bool> opensInGameMode() =>
    Link('${_units.path}/gamescope-session.target.wants/$_unit').exists();

Future<void> _readUnits() async {
  try {
    await Process.run('systemctl', ['--user', 'daemon-reload']);
  } on ProcessException {
    throw PlatformExceptionText('This computer does not use systemd.');
  }
}

Future<void> openInGameMode(bool on) async {
  final unit = File('${_units.path}/$_unit');
  final link = Link('${_units.path}/gamescope-session.target.wants/$_unit');
  if (!on) {
    if (await link.exists()) await link.delete();
    if (await unit.exists()) await unit.delete();
    if (await _script.exists()) await _script.delete();
    await _readUnits();
    return;
  }
  final shortcut = await tintcadeShortcut();
  if (shortcut == null) {
    throw PlatformExceptionText('Add Tintcade to Steam first.');
  }
  await _script.parent.create(recursive: true);
  await _script.writeAsString(gameModeScript(shortcut.appid));
  await link.parent.create(recursive: true);
  await unit.writeAsString(gameModeUnit(_script.path));
  if (!await link.exists()) await link.create('../$_unit');
  await _readUnits();
}
