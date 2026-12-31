part of '../steam.dart';

/// When Steam updates a game. The numbers are those of AutoUpdateBehavior.
enum SteamUpdates {
  shared('Same as my other games', 0),
  always('Always', 3),
  first('Always, before other games', 2),
  onLaunch('Only when I play it', 1);

  const SteamUpdates(this.label, this._number);

  final String label;
  final int _number;

  static SteamUpdates? of(Object? number) => values
      .where((updates) => '${updates._number}' == '$number')
      .firstOrNull;
}

File _manifestOf(int appid, String installPath) =>
    File('${File(installPath).parent.parent.path}/appmanifest_$appid.acf');

/// What the manifest next to the game says, for when Steam is closed. Null when
/// there is none.
Future<SteamUpdates?> savedSteamUpdates(int appid, String installPath) async {
  try {
    final manifest =
        parseSteamManifest(await _manifestOf(appid, installPath).readAsString());
    return SteamUpdates.of(manifest['AutoUpdateBehavior'] ?? 0);
  } on FileSystemException {
    return null;
  }
}

/// Writes it there. An open Steam would write its own over it, and is asked with
/// [SteamApps.setUpdates] instead.
Future<void> saveSteamUpdates(
  int appid,
  String installPath,
  SteamUpdates updates, {
  bool Function() steamRunning = _steamProcessRunning,
}) async {
  if (steamRunning()) {
    throw PlatformExceptionText(
      'Steam did not answer. Open Steam and try again.',
    );
  }
  final manifest = _manifestOf(appid, installPath);
  final text = await manifest.readAsString();
  final next = setVdfValueText(
    text,
    ['AppState', 'AutoUpdateBehavior'],
    '${updates._number}',
  );
  if (next != text) await _writeSteamText(manifest, next);
}
