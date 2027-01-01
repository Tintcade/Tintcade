import 'dart:io';

import 'platform.dart' show PlatformExceptionText;
import 'steam.dart';

File get gameModeScript =>
    File('${File(Platform.resolvedExecutable).parent.path}/game-mode.sh');

Future<String> _gameMode(String what) async {
  if (!await gameModeScript.exists()) {
    throw PlatformExceptionText(
      'Install Tintcade with its Steam Deck installer first.',
    );
  }
  final ProcessResult result;
  try {
    result = await Process.run(gameModeScript.path, [what]);
  } on ProcessException {
    throw PlatformExceptionText('Game Mode could not be changed.');
  }
  if (result.exitCode != 0) {
    final said = '${result.stderr}'.trim();
    throw PlatformExceptionText(
      said.isEmpty ? 'Game Mode could not be changed.' : said,
    );
  }
  return '${result.stdout}'.trim();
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

Future<bool> replacesSteam() async =>
    await gameModeScript.exists() && await _gameMode('state') == 'on';

Future<void> replaceSteam(bool on) => _gameMode(on ? 'on' : 'off');

Future<void> switchToDesktop() => _gameMode('desktop');

Future<void> switchToSteam() => _gameMode('steam');
