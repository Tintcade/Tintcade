part of '../steam.dart';

final integratedSteam = IntegratedSteam(
  home: Directory('${tintcadeAppsDir().absolute.path}/Aurelia'),
  sessionFile: steamSessionFile(),
);

class SteamStatus {
  const SteamStatus({
    this.message,
    this.progress,
    this.error,
    this.conflict = false,
  });

  final String? message;
  final double? progress;
  final String? error;
  final bool conflict;
}

class IntegratedSteam extends ValueNotifier<SteamStatus> {
  IntegratedSteam({
    required this.home,
    this.sessionFile,
    this.configBase,
    this.binaryPath,
    this.launchGrace = const Duration(milliseconds: 1200),
  }) : super(const SteamStatus());

  final Directory home;
  final File? sessionFile;
  final Directory? configBase;
  final String? binaryPath;
  final Duration launchGrace;
  bool _enabled = false;
  bool _start = false;
  HttpClient? _download;
  Future<String>? _binary;
  Future<void> _pending = Future.value();
  final Set<Process> _plays = {};

  Directory get _configDirectory => configBase ?? configDir();

  String get _targetBinary => binaryPath ?? '${home.path}/aurelia';

  String? get _envBinary {
    final path = Platform.environment['AURELIA_BIN'];
    if (path == null || path.isEmpty) return null;
    return File(path).existsSync() ? path : null;
  }

  Future<String> ensureBinary({void Function(double)? onProgress}) async {
    final override = _envBinary;
    if (override != null) return override;
    final target = File(_targetBinary);
    if (await target.exists()) return target.path;
    final future = _binary ??= _downloadBinary(onProgress);
    try {
      return await future;
    } catch (_) {
      if (identical(_binary, future)) _binary = null;
      rethrow;
    }
  }

  Future<String> _downloadBinary(void Function(double)? onProgress) async {
    final client = _download = HttpClient();
    try {
      await installAurelia(
        home,
        client,
        (fraction) => onProgress?.call(fraction),
      );
      return _targetBinary;
    } finally {
      if (identical(_download, client)) _download = null;
      client.close(force: true);
    }
  }

  Future<void> configure({required bool enabled, required bool start}) {
    enabled = enabled && Platform.isLinux;
    if (_enabled == enabled && _start == start) return _pending;
    _enabled = enabled;
    _start = start;
    if (!enabled) {
      _download?.close(force: true);
      _download = null;
    }
    return _queue();
  }

  Future<void> retry() => _queue();

  Future<void> _queue() {
    _pending = _pending.then((_) async {
      try {
        await _sync();
      } catch (error) {
        if (_enabled) value = SteamStatus(error: errorText(error));
      }
    });
    return _pending;
  }

  Future<void> _sync() async {
    value = const SteamStatus();
    if (!_enabled) return;
    if (_envBinary == null && !await File(_targetBinary).exists()) {
      const label = 'Downloading Aurelia…';
      value = const SteamStatus(message: label, progress: 0);
      await ensureBinary(onProgress: (fraction) {
        if (!_enabled) return;
        if (fraction >= 1) {
          if (value.message != 'Verifying Aurelia…') {
            value = const SteamStatus(message: 'Verifying Aurelia…');
          }
        } else if ((fraction * 100).floor() !=
            ((value.progress ?? 0) * 100).floor()) {
          value = SteamStatus(message: label, progress: fraction);
        }
      });
    }
    if (_enabled) value = const SteamStatus();
  }

  Future<bool> launchGame(int appid) async {
    if (!_enabled || !Platform.isLinux) return false;
    final binary = await ensureBinary();
    final file = sessionFile;
    final session = file == null ? null : await _readSession(file);
    final accountDir = session == null || session.id.isEmpty
        ? null
        : aureliaAccountDir(session.id, _configDirectory);
    if (session == null ||
        accountDir == null ||
        !await accountDir.exists()) {
      throw PlatformExceptionText('Log in to Steam first.');
    }
    final process = await Process.start(
      binary,
      ['play', '$appid', '--steam-mode', 'none', '--json'],
      environment: {
        'AURELIA_CONFIG_DIR': accountDir.path,
        'AURELIA_NO_DAEMON': '1',
      },
    );
    final errors = <String>[];
    final outDone =
        process.stdout.drain<void>().catchError((_) {});
    final errDone = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          errors.add(line);
          if (errors.length > 40) errors.removeAt(0);
        })
        .asFuture<void>()
        .catchError((_) {});
    var exited = false;
    int? code;
    final waitExit = process.exitCode.then((value) {
      exited = true;
      code = value;
    });
    await Future.any([
      waitExit,
      Future<void>.delayed(launchGrace),
    ]);
    if (exited && code != 0) {
      await Future.wait([outDone, errDone]);
      throw PlatformExceptionText(
        aureliaErrorText(errors.join('\n')) ??
            (errors.join('\n').trim().isNotEmpty
                ? errors.join('\n').trim()
                : 'Could not launch the game with Aurelia.'),
      );
    }
    _plays.add(process);
    unawaited(waitExit.whenComplete(() {
      _plays.remove(process);
    }));
    unawaited(outDone);
    unawaited(errDone);
    return true;
  }
}
