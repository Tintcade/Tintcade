part of '../steam.dart';

const steamSourceIntegrated = 'integrated';
const steamSourceExisting = 'existing';

const steamSilentFlags = [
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
];

bool _steamGameProcessRunning({int? appid}) {
  if (!Platform.isLinux) return false;
  final pattern = RegExp(r'SteamLaunch\s+AppId=(\d+)');
  try {
    for (final entity in Directory('/proc').listSync()) {
      final pid = int.tryParse(entity.path.split('/').last);
      if (pid == null) continue;
      try {
        final raw = File('${entity.path}/cmdline').readAsStringSync();
        final text = raw.replaceAll('\u0000', ' ');
        final match = pattern.firstMatch(text);
        if (match == null) continue;
        if (appid == null || int.tryParse(match.group(1) ?? '') == appid) {
          return true;
        }
      } catch (_) {}
    }
  } catch (_) {}
  return false;
}

List<int> _steamGamePids(int appid) {
  if (!Platform.isLinux) return const [];
  final pattern = RegExp('SteamLaunch\\s+AppId=$appid(?![0-9])');
  final pids = <int>[];
  try {
    for (final entity in Directory('/proc').listSync()) {
      final pid = int.tryParse(entity.path.split('/').last);
      if (pid == null) continue;
      try {
        final raw = File('${entity.path}/cmdline').readAsStringSync();
        final text = raw.replaceAll('\u0000', ' ');
        if (pattern.hasMatch(text)) pids.add(pid);
      } catch (_) {}
    }
  } catch (_) {}
  return pids;
}

List<int> _processTree(Iterable<int> roots) {
  final children = <int, List<int>>{};
  try {
    for (final entity in Directory('/proc').listSync()) {
      final pid = int.tryParse(entity.path.split('/').last);
      if (pid == null) continue;
      try {
        final stat = File('${entity.path}/stat').readAsStringSync();
        final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
        final parent = int.tryParse(fields[1]);
        if (parent != null) children.putIfAbsent(parent, () => []).add(pid);
      } catch (_) {}
    }
  } catch (_) {}
  final tree = <int>[];
  final queue = [...roots];
  final seen = <int>{};
  while (queue.isNotEmpty) {
    final pid = queue.removeLast();
    if (!seen.add(pid)) continue;
    tree.add(pid);
    queue.addAll(children[pid] ?? const []);
  }
  return tree;
}

bool _signalSteamGame(int appid, bool force) {
  final roots = _steamGamePids(appid);
  if (roots.isEmpty) return true;
  final signal = force ? ProcessSignal.sigkill : ProcessSignal.sigterm;
  var killed = false;
  for (final target in _processTree(roots).reversed) {
    if (target == pid) continue;
    try {
      if (Process.killPid(target, signal)) killed = true;
    } catch (_) {}
  }
  return killed;
}

Future<GameProcess> followSteamGame(
  int appid, {
  Duration startTimeout = const Duration(seconds: 90),
}) async {
  if (!Platform.isLinux) {
    throw PlatformExceptionText(
      'Steam game launching is not available on this platform yet.',
    );
  }
  final started = DateTime.now();
  while (!_steamGameProcessRunning(appid: appid)) {
    if (DateTime.now().difference(started) >= startTimeout) {
      throw PlatformExceptionText('The game did not start in Steam.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  final exited = Completer<void>();
  unawaited(() async {
    var gone = 0;
    while (gone < 2) {
      await Future<void>.delayed(const Duration(seconds: 1));
      gone = _steamGameProcessRunning(appid: appid) ? 0 : gone + 1;
    }
    exited.complete();
  }());
  return GameProcess(exited.future, (force) async {
    return _signalSteamGame(appid, force);
  });
}

String? _findExecutableOnPath(String name) {
  final path = Platform.environment['PATH'];
  if (path == null) return null;
  for (final dir in path.split(':')) {
    if (dir.isEmpty) continue;
    final file = File('$dir/$name');
    if (!file.existsSync()) continue;
    try {
      if (file.statSync().mode & 0x49 != 0) return file.path;
    } catch (_) {}
  }
  return null;
}

class SteamClientStatus {
  const SteamClientStatus({this.message, this.progress, this.error});

  final String? message;
  final double? progress;
  final String? error;
}

String? findExistingSteamRoot({List<String>? roots, String? ownRoot}) {
  final skip = _canonicalPath(
    Directory(ownRoot ?? '${tintcadeAppsDir().absolute.path}/Steam').path,
  );
  for (final root in roots ?? steamInstallRoots()) {
    final canonical = _canonicalPath(root);
    if (canonical == skip) continue;
    if (!Directory(canonical).existsSync()) continue;
    if (File('$canonical/steam.sh').existsSync()) return canonical;
  }
  return null;
}

class SteamClient extends ValueNotifier<SteamClientStatus> {
  SteamClient({
    Directory? home,
    String? Function()? existingRoot,
    Future<void> Function(
      Directory home,
      HttpClient client,
      void Function(double) onProgress,
      bool Function() cancelled,
    )? installer,
    bool Function()? processRunning,
    bool Function({int? appid})? gameProcessRunning,
    Directory? stateDir,
    this.launchGrace = const Duration(milliseconds: 1200),
    this.watchGames = true,
    this.gameStartTimeout = const Duration(minutes: 5),
    this.gameExitDelay = const Duration(seconds: 3),
  })  : home = home ??
            Directory('${tintcadeAppsDir().absolute.path}/Steam'),
        _existingRoot = existingRoot ?? (() => findExistingSteamRoot()),
        _installer = installer ??
            ((home, client, progress, cancelled) => installOwnSteam(
                  home,
                  client,
                  progress,
                  cancelled: cancelled,
                )),
        _processRunning = processRunning ?? _steamProcessRunning,
        _gameProcessRunning = gameProcessRunning ?? _steamGameProcessRunning,
        stateDir = stateDir ?? configDir(),
        super(const SteamClientStatus());

  final Directory home;
  final Directory stateDir;
  final String? Function() _existingRoot;
  final Future<void> Function(
    Directory home,
    HttpClient client,
    void Function(double) onProgress,
    bool Function() cancelled,
  ) _installer;
  final bool Function() _processRunning;
  final bool Function({int? appid}) _gameProcessRunning;
  final Duration launchGrace;
  final bool watchGames;
  final Duration gameStartTimeout;
  final Duration gameExitDelay;

  bool _enabled = false;
  String _source = 'integrated';
  int _load = 0;
  HttpClient? _download;
  Future<void>? _installing;
  Future<void> _pending = Future.value();
  String? _ownedRoot;
  int _launchToken = 0;
  final _overlayEvents = StreamController<SteamOverlayRequest>.broadcast();
  final List<SteamOverlayRequest> _pendingOverlayEvents = [];

  Stream<SteamOverlayRequest> get overlayEvents => _overlayEvents.stream;

  Stream<void> get overlayRequests => _overlayEvents.stream.map((_) {});

  /// Requests that arrived before the overlay helper attached to the game.
  List<SteamOverlayRequest> takePendingOverlayRequests() {
    final pending = List<SteamOverlayRequest>.from(_pendingOverlayEvents);
    _pendingOverlayEvents.clear();
    return pending;
  }

  void clearPendingOverlayRequests() => _pendingOverlayEvents.clear();

  @override
  void dispose() {
    unawaited(_overlayEvents.close());
    super.dispose();
  }

  File get _toastBackupFile =>
      File('${stateDir.path}/steam-session-toasts.json');
  File get _webBackupFile =>
      File('${stateDir.path}/steam-session-web.json');

  Future<void> _restoreToastSettings() async {
    try {
      await restoreSteamToastsTemporarily(_toastBackupFile);
    } catch (_) {}
  }

  Future<void> _restoreWebHelperSettings() async {
    try {
      await restoreSteamWebHelperSettingsTemporarily(_webBackupFile);
    } catch (_) {}
  }

  Future<void> _restoreSessionSettings() async {
    await _restoreToastSettings();
    await _restoreWebHelperSettings();
  }

  Future<void> configure({required bool enabled, required String source}) {
    enabled = enabled && Platform.isLinux;
    if (_enabled == enabled && _source == source) return _pending;
    final sourceChanged = _source != source;
    _enabled = enabled;
    _source = source;
    _load += 1;
    if (!enabled) {
      _download?.close(force: true);
      _download = null;
      _installing = null;
    }
    _pending = _pending.then((_) async {
      if (!enabled || sourceChanged) await _shutdownOwned();
      try {
        await _sync();
      } catch (error) {
        if (_enabled) value = SteamClientStatus(error: errorText(error));
      }
    });
    return _pending;
  }

  Future<void> retry() => _queue();

  Future<void> _queue() {
    _pending = _pending.then((_) async {
      try {
        await _sync();
      } catch (error) {
        if (_enabled) value = SteamClientStatus(error: errorText(error));
      }
    });
    return _pending;
  }

  Future<void> _runShutdown(String root) async {
    final script = File('$root/steam.sh');
    if (!await script.exists()) return;
    try {
      final process = await Process.start(
        script.path,
        ['-shutdown'],
        workingDirectory: root,
      );
      unawaited(process.stdout.drain<void>().catchError((_) {}));
      unawaited(process.stderr.drain<void>().catchError((_) {}));
      await process.exitCode.timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          process.kill();
          return -1;
        },
      );
    } catch (_) {}
  }

  Future<void> _waitStopped(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (_processRunning() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<void> _shutdownOwned() async {
    final root = _ownedRoot;
    _launchToken += 1;
    if (root == null) {
      await _restoreSessionSettings();
      return;
    }
    _ownedRoot = null;
    if (!_processRunning()) {
      await _restoreSessionSettings();
      return;
    }
    await _runShutdown(root);
    await _waitStopped(const Duration(seconds: 4));
    await _restoreSessionSettings();
  }

  Future<void> _stopUnmanagedSteam(String root) async {
    if (_ownedRoot != null) return;
    if (!_processRunning()) return;
    if (_gameProcessRunning()) return;
    await _runShutdown(root);
    await _waitStopped(const Duration(seconds: 8));
  }

  void _watchGame(String root, int appid) {
    if (!watchGames) return;
    final token = ++_launchToken;
    unawaited(_monitorGame(root, appid, token));
  }

  Future<void> _monitorGame(String root, int appid, int token) async {
    final started = DateTime.now();
    var appeared = false;
    while (_ownedRoot == root && _launchToken == token) {
      if (_gameProcessRunning(appid: appid)) {
        appeared = true;
        break;
      }
      if (DateTime.now().difference(started) >= gameStartTimeout) break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (_ownedRoot != root || _launchToken != token) return;
    if (!appeared) {
      await Future<void>.delayed(gameExitDelay);
      if (_ownedRoot == root &&
          _launchToken == token &&
          !_gameProcessRunning()) {
        await _shutdownOwned();
      }
      return;
    }
    while (_ownedRoot == root && _launchToken == token) {
      if (!_gameProcessRunning()) {
        await Future<void>.delayed(gameExitDelay);
        if (!_gameProcessRunning()) break;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    if (_ownedRoot == root && _launchToken == token) {
      await _shutdownOwned();
    }
  }

  Future<void> _sync() async {
    value = const SteamClientStatus();
    if (!_enabled) return;
    final load = _load;
    if (_source == 'existing') {
      if (_existingRoot() == null) {
        throw PlatformExceptionText('Installed Steam was not found.');
      }
      return;
    }
    await ensureInstalled();
    if (!_enabled || load != _load) return;
    if (!_processRunning()) {
      try {
        await cleanSteamFiles(root: home, checkRunning: false);
      } catch (_) {}
    }
    if (_enabled && load == _load) value = const SteamClientStatus();
  }

  Future<void> ensureInstalled() async {
    if (await File('${home.path}/steam.sh').exists()) return;
    final running = _installing;
    if (running != null) return running;
    final future = _install();
    _installing = future;
    try {
      await future;
    } finally {
      if (identical(_installing, future)) _installing = null;
    }
  }

  Future<void> _install() async {
    final load = _load;
    final client = _download = HttpClient();
    try {
      const label = 'Downloading Tintcade Steam…';
      if (_enabled) {
        value = const SteamClientStatus(message: label, progress: 0);
      }
      await _installer(
        home,
        client,
        (fraction) {
          if (!_enabled || load != _load) return;
          if (fraction >= 0.9) {
            if (value.message != 'Setting up Tintcade Steam…') {
              value = const SteamClientStatus(
                message: 'Setting up Tintcade Steam…',
              );
            }
          } else if ((fraction * 100).floor() !=
              ((value.progress ?? -1) * 100).floor()) {
            value = SteamClientStatus(message: label, progress: fraction);
          }
        },
        () => load != _load,
      );
    } finally {
      if (identical(_download, client)) _download = null;
      client.close(force: true);
    }
  }

  Future<bool> launchGame(int appid, {String? source}) async {
    if (!Platform.isLinux) return false;
    final selected = source ?? _source;
    if (selected == 'existing') {
      final root = _existingRoot();
      if (root == null) {
        throw PlatformExceptionText('Installed Steam was not found.');
      }
      await _launch(root, appid);
      return true;
    }
    await ensureInstalled();
    await _launch(home.path, appid);
    return true;
  }

  Future<void> _launch(String root, int appid) async {
    final script = File('$root/steam.sh');
    if (!await script.exists()) {
      throw PlatformExceptionText('Steam is not ready. Try again.');
    }
    await _stopUnmanagedSteam(root);
    final wasRunning = _processRunning() || _ownedRoot != null;
    if (!wasRunning) {
      await _restoreSessionSettings();
      try {
        await setSteamOverlayEnabled(appid, false, root: root);
      } catch (_) {}
      try {
        await disableSteamToastsTemporarily(root, _toastBackupFile);
      } catch (_) {}
      try {
        await disableSteamWebHelperSettingsTemporarily(root, _webBackupFile);
      } catch (_) {}
    }
    final args = [
      if (!wasRunning) ...steamSilentFlags,
      ...steamLaunchArgs(appid),
    ];
    var privateRunner =
        !wasRunning ? _findExecutableOnPath('dbus-run-session') : null;
    if (privateRunner == null && !wasRunning) {
      for (final path in [
        '/usr/bin/dbus-run-session',
        '/bin/dbus-run-session',
      ]) {
        if (File(path).existsSync()) {
          privateRunner = path;
          break;
        }
      }
    }
    final executable = privateRunner ?? script.path;
    final launchArgs =
        privateRunner == null ? args : ['--', script.path, ...args];
    final protonLog = Platform.environment['PROTON_LOG'] ?? '';
    final traceOverlay = !wasRunning &&
        (Platform.environment['DISPLAY'] ?? '').isNotEmpty &&
        (protonLog.isEmpty || protonLog == '0');
    final wineDebug = Platform.environment['WINEDEBUG'] ?? '-all';
    final process = await Process.start(
      executable,
      launchArgs,
      workingDirectory: root,
      environment: {
        'MILLENNIUM_RUNTIME_PATH_X64': '/nonexistent/tintcade-millennium',
        if (traceOverlay) ...{
          'STEAM_RUNTIME_LOGGER': '0',
          'WINEDEBUG': '$wineDebug,trace+steamclient',
        },
      },
    );
    final errors = <String>[];
    Future<void> readOutput(Stream<List<int>> output, {bool stderr = false}) {
      return output
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
            if (traceOverlay && line.contains(':trace:steamclient:')) {
              final request = parseSteamOverlayRequest(line);
              if (request != null) {
                _pendingOverlayEvents.add(request);
                if (_pendingOverlayEvents.length > 32) {
                  _pendingOverlayEvents.removeAt(0);
                }
                if (!_overlayEvents.isClosed) _overlayEvents.add(request);
              }
            } else if (stderr) {
              errors.add(line);
              if (errors.length > 40) errors.removeAt(0);
            }
          })
          .asFuture<void>()
          .catchError((_) {});
    }

    final outDone = readOutput(process.stdout);
    final errDone = readOutput(process.stderr, stderr: true);
    var exited = false;
    int? code;
    final waitExit = process.exitCode.then((value) {
      exited = true;
      code = value;
    });
    await Future.any([waitExit, Future<void>.delayed(launchGrace)]);
    if (exited && code != 0) {
      await Future.wait([outDone, errDone]);
      final text = errors.join('\n').trim();
      throw PlatformExceptionText(
        text.isNotEmpty ? text : 'Could not launch the game with Steam.',
      );
    }
    if (!wasRunning) {
      _ownedRoot = root;
      final ownedRoot = root;
      unawaited(waitExit.then((_) {
        if (_ownedRoot == ownedRoot) _ownedRoot = null;
      }));
      _watchGame(root, appid);
    }
    unawaited(outDone);
    unawaited(errDone);
  }
}

final steamClient = SteamClient();
