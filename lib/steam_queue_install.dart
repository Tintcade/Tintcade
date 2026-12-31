part of 'store_install.dart';

// Bits of StateFlags in Steam's manifests.
const _steamUpdateRequired = 2;
const _steamUpdateStarted = 1024;

// AutoUpdateBehavior
const _onLaunch = 1;

/// Has Steam install a game without its interface or another sign-in: with
/// Steam closed the game is put on its list, and Steam downloads what is on
/// there when it starts.
class SteamQueueInstall extends StoreInstall {
  SteamQueueInstall(
    super.game,
    super.destination, {
    required this.folder,
    required this.closeSteam,
    this.startSteam = startSteamSilently,
    this.interval = const Duration(seconds: 1),
    this.answerTimeout = const Duration(minutes: 10),
  });

  /// When the user wants a paused game updated, as pausing uses that setting.
  static final _wanted = <int, int>{};

  static Future<SteamQueueInstall> prepare(Game game, Directory library) async {
    final root = await currentSteamRoot();
    if (root == null) throw PlatformExceptionText('Steam was not found.');
    final folder = (await steamAppInfo(root, game.steamId!))?.installDir ?? '';
    if (folder.isEmpty ||
        folder.startsWith('.') ||
        folder.contains(RegExp(r'[/\\"\n]'))) {
      throw PlatformExceptionText('Steam does not know this game yet.');
    }
    return SteamQueueInstall(
      game,
      library,
      folder: folder,
      closeSteam: () => steamClient.shutdown(root),
    );
  }

  /// The game's folder in the library.
  final String folder;

  /// Steam only reads its list while starting, and writes it when it exits.
  final Future<void> Function() closeSteam;
  final Future<void> Function() startSteam;
  final Duration interval;
  final Duration answerTimeout;
  bool _stopped = false;

  /// [stop] is changing Steam's list.
  bool _stopping = false;
  int _received = 0;
  double _speed = 0;
  final _sinceReceived = Stopwatch();

  int get _appid => game.steamId!;

  String get _steamapps => '${destination.path}/steamapps';

  File get _manifest => File('$_steamapps/appmanifest_$_appid.acf');

  Future<void> _write({required bool download}) async {
    final name = game.name.replaceAll(RegExp(r'["\\\n]'), ' ');
    final text = await _manifest.exists()
        ? await _manifest.readAsString()
        : '"AppState"\n{\n'
            '\t"appid"\t\t"$_appid"\n'
            '\t"Universe"\t\t"1"\n'
            '\t"name"\t\t"$name"\n'
            '\t"StateFlags"\t\t"$_steamUpdateRequired"\n'
            '\t"installdir"\t\t"$folder"\n'
            '\t"AutoUpdateBehavior"\t\t"0"\n'
            '}\n';
    String put(String text, String key, int value) => text.replaceFirst(
          RegExp('"$key"\\s+"\\d*"'),
          '"$key"\t\t"$value"',
        );
    final flags =
        _steamUpdateRequired | (download ? _steamUpdateStarted : 0);
    final now =
        int.tryParse(parseSteamManifest(text)['AutoUpdateBehavior'] ?? '') ?? 0;
    if (!download && now != _onLaunch) _wanted[_appid] = now;
    // "Only when I play it" would keep Steam from downloading it now.
    final behavior = !download
        ? _onLaunch
        : now == _onLaunch
            ? _wanted.remove(_appid) ?? 0
            : now;
    final changed = File('${_manifest.path}.tintcade');
    await changed.parent.create(recursive: true);
    await changed.writeAsString(
      put(put(text, 'StateFlags', flags), 'AutoUpdateBehavior', behavior),
      flush: true,
    );
    await changed.rename(_manifest.path);
  }

  Future<void> _whileClosed(Future<void> Function() change) async {
    await closeSteam();
    try {
      await change();
    } finally {
      await startSteam();
    }
  }

  Future<Map<String, String>?> _read() async {
    try {
      return parseSteamManifest(await _manifest.readAsString());
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<Game?> run(void Function() onProgress) async {
    progress.phase = 'Starting Steam';
    onProgress();
    final before = await _read();
    if (_stopped) return null;
    if (before == null ||
        before['AutoUpdateBehavior'] == '$_onLaunch' &&
            before['StateFlags'] != '4') {
      await _whileClosed(() => _write(download: true));
    } else {
      await startSteam();
    }
    final waiting = Stopwatch()..start();
    while (!_stopped) {
      final now = await _read();
      if (_stopped) break;
      if (_stopping) {
        await Future<void>.delayed(interval);
        continue;
      }
      if (now == null) {
        throw PlatformExceptionText('The install was cancelled in Steam.');
      }
      if (now['StateFlags'] == '4') {
        final entry = await recordSteamInstall(_appid, destination);
        return game.copyWith(installed: true, installPath: entry.installPath);
      }
      _show(now);
      if (progress.total == 0 && waiting.elapsed >= answerTimeout) {
        throw PlatformExceptionText('Steam did not start the install.');
      }
      onProgress();
      await Future<void>.delayed(interval);
    }
    return null;
  }

  void _show(Map<String, String> manifest) {
    int number(String key) => int.tryParse(manifest[key] ?? '') ?? 0;
    final received = number('BytesDownloaded');
    final total = number('BytesToDownload');
    // Steam updates its list only now and then.
    if (received != _received) {
      final seconds = _sinceReceived.elapsedMilliseconds / 1000;
      _speed = received > _received && seconds > 0
          ? (received - _received) / seconds
          : 0;
      _received = received;
      _sinceReceived
        ..reset()
        ..start();
    }
    progress.steam((
      active: total > 0,
      paused: false,
      received: received,
      total: total,
      bytesPerSecond: _speed,
      seconds: _speed > 0 ? (total - received) ~/ _speed : 0,
      state: '',
      needsUser: false,
    ));
  }

  @override
  Future<void> stop({required bool pause}) async {
    _stopping = true;
    try {
      if (await _manifest.exists()) await _remove(pause: pause);
      _stopped = true;
    } finally {
      _stopping = false;
    }
  }

  Future<void> _remove({required bool pause}) => _whileClosed(() async {
        if ((await _read())?['StateFlags'] == '4') return;
        if (pause) return _write(download: false);
        await _manifest.delete();
        final partial = Directory('$_steamapps/downloading/$_appid');
        if (await partial.exists()) await partial.delete(recursive: true);
        try {
          // Fails when it holds anything, such as files of the user.
          await Directory('$_steamapps/common/$folder').delete();
        } on FileSystemException {
          // Kept.
        }
      });

  // Steam carries on by itself.
  @override
  Future<void> leave() async => _stopped = true;
}
