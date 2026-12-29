import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'epic.dart';
import 'game_library.dart';
import 'paths.dart';
import 'platform.dart' show PlatformExceptionText;
import 'steam.dart';

part 'aurelia_install.dart';
part 'steam_queue_install.dart';

const _mib = 1024 * 1024;

class InstallProgress {
  int received = 0;
  int total = 0;
  double? fraction;
  double speed = 0;
  int? seconds;
  String phase = 'Preparing';
  String? failure;

  void steam(SteamInstallProgress now) {
    received = now.received;
    total = now.total;
    fraction = total > 0 ? (received / total).clamp(0, 1) : null;
    speed = now.bytesPerSecond / _mib;
    seconds = now.seconds > 0 ? now.seconds : null;
    phase = now.needsUser
        ? 'Waiting for you in Steam'
        : now.paused
            ? 'Paused in Steam'
            : !now.active
                ? 'Queued in Steam'
                : total == 0
                    ? 'Preparing'
                    : received >= total
                        ? 'Installing'
                        : 'Downloading';
  }

  /// Takes one of Aurelia's progress lines; false when it is something else.
  bool aurelia(String line) {
    if (!line.startsWith('{')) return false;
    final Map<String, dynamic> raw;
    try {
      raw = jsonDecode(line) as Map<String, dynamic>;
    } on FormatException {
      return false;
    }
    if (raw['event'] != 'progress') return false;
    int number(String key) => raw[key] is num ? (raw[key] as num).toInt() : 0;
    received = number('bytes_downloaded');
    total = number('total_bytes');
    fraction = total > 0 ? (received / total).clamp(0, 1) : null;
    speed = number('speed_bps') / _mib;
    seconds = raw['eta_seconds'] is num ? number('eta_seconds') : null;
    phase = switch (raw['state']) {
      'verifying' => 'Checking files',
      'moving' => 'Installing',
      'queued' => 'Preparing',
      _ when total > 0 && received >= total => 'Installing',
      _ => 'Downloading',
    };
    return true;
  }

  static final _size = RegExp(r'Download size: ([\d.]+) MiB');
  static final _received = RegExp(r'Downloaded: ([\d.]+) MiB');
  static final _speed = RegExp(r'Download\s+- ([\d.]+) MiB/s');
  static final _percent = RegExp(r'Progress: ([\d.]+)%');
  static final _eta = RegExp(r'ETA: (\d+):(\d+):(\d+)');

  void legendary(String line) {
    double? value(RegExp pattern) =>
        double.tryParse(pattern.firstMatch(line)?[1] ?? '');
    if (value(_size) case final mb?) total = (mb * _mib).round();
    if (value(_received) case final mb?) received = (mb * _mib).round();
    if (value(_speed) case final rate?) speed = rate;
    if (value(_percent) case final percent?) {
      fraction = (percent / 100).clamp(0, 1);
      phase = percent >= 100 ? 'Installing' : 'Downloading';
    }
    final eta = _eta.firstMatch(line);
    if (eta != null) {
      seconds =
          int.parse(eta[1]!) * 3600 +
          int.parse(eta[2]!) * 60 +
          int.parse(eta[3]!);
    }
    if (line.contains('Login failed')) {
      failure = 'Sign in to Epic Games and retry.';
    }
    if (line.toLowerCase().contains('not enough') && line.contains('space')) {
      failure = 'Free up disk space and retry.';
    }
    if (line.contains('Installation failed') ||
        line.contains('Writing for ') && line.contains('failed')) {
      failure ??= 'Legendary could not finish installing this game.';
    }
  }
}

List<String> installStores(Game game) => [
  if (game.store == 'Steam' && (game.steamId ?? 0) > 0) 'Steam',
  if (game.epic?.launcher == 'legendary') 'Epic',
];

/// One install, handed to the launcher that owns the game.
abstract class StoreInstall {
  StoreInstall(this.game, this.destination);

  final Game game;
  final Directory destination;
  final progress = InstallProgress();

  static Future<StoreInstall> prepare(Game game, String store) async {
    if (game.installed || !installStores(game).contains(store)) {
      throw PlatformExceptionText('This game is unavailable for installation.');
    }
    if (store == 'Steam') return SteamInstall.prepare(game);
    final folder = tintcadeAppsDir();
    await folder.create(recursive: true);
    return EpicInstall(
      game,
      legendaryExecutable,
      Directory(legendaryRoot()),
      folder,
    );
  }

  /// Runs until the store is done. Returns the installed game, or null when
  /// [stop] ended it first.
  Future<Game?> run(void Function() onProgress);

  Future<void> stop({required bool pause});

  /// Tintcade is closing.
  Future<void> leave();
}

/// Steam does the downloading in the background; Tintcade tells it what to do
/// and shows how far it is.
class SteamInstall extends StoreInstall {
  SteamInstall(
    super.game,
    super.destination, {
    required this.connect,
    this.libraries = steamLibraryRoots,
    this.interval = const Duration(seconds: 1),
    this.answerTimeout = const Duration(minutes: 10),
  });

  static Future<StoreInstall> prepare(Game game) async {
    final library =
        Directory(steamLibraryRoots().firstOrNull ?? tintcadeAppsDir().path);
    if (await steamBrowserOff()) {
      try {
        return await AureliaInstall.prepare(game, library);
      } on NoAureliaSession {
        return SteamQueueInstall.prepare(game, library);
      }
    }
    return SteamInstall(
      game,
      library,
      connect: () async => SteamInstaller.on(await openSteamUi()),
    );
  }

  final Future<SteamInstaller> Function() connect;
  final List<String> Function() libraries;
  final Duration interval;
  final Duration answerTimeout;
  SteamInstaller? _steam;
  bool _stopped = false;

  int get _appid => game.steamId!;

  File? _manifest() {
    for (final root in libraries()) {
      final file = File('$root/steamapps/appmanifest_$_appid.acf');
      if (file.existsSync()) return file;
    }
    return null;
  }

  @override
  Future<Game?> run(void Function() onProgress) async {
    progress.phase = 'Starting Steam';
    onProgress();
    final steam = _steam = await connect();
    try {
      return await _follow(steam, onProgress);
    } on SocketException {
      throw PlatformExceptionText('Steam closed before the install finished.');
    } finally {
      _steam = null;
      unawaited(steam.close());
    }
  }

  Future<Game?> _follow(SteamInstaller steam, void Function() onProgress) async {
    if (_stopped) return null;
    var seen = _manifest() != null;
    if (seen) {
      await steam.resume(_appid);
    } else {
      final start = await steam.start(_appid);
      switch (start.result) {
        case 'started' || 'window':
          break;
        case 'space':
          throw PlatformExceptionText(
            'Not enough space: ${formatSizeBytes(start.required)} needed, '
            '${formatSizeBytes(start.available)} free.',
          );
        default:
          throw PlatformExceptionText('Steam could not install this game.');
      }
    }
    final waiting = Stopwatch()..start();
    while (!_stopped) {
      final file = _manifest();
      if (file == null) {
        if (seen) {
          throw PlatformExceptionText('The install was cancelled in Steam.');
        }
        if (waiting.elapsed >= answerTimeout) {
          throw PlatformExceptionText('Steam did not start the install.');
        }
      } else {
        seen = true;
        const installed = '4';
        final manifest = parseSteamManifest(await file.readAsString());
        if (manifest['StateFlags'] == installed) {
          final entry = await recordSteamInstall(_appid, file.parent.parent);
          return game.copyWith(installed: true, installPath: entry.installPath);
        }
      }
      progress.steam(await steam.progress(_appid));
      onProgress();
      await Future<void>.delayed(interval);
    }
    return null;
  }

  @override
  Future<void> stop({required bool pause}) async {
    final steam = _steam;
    if (steam != null) {
      await (pause ? steam.pause(_appid) : steam.cancel(_appid));
    }
    _stopped = true;
  }

  // Steam carries on by itself.
  @override
  Future<void> leave() async => _stopped = true;
}

class EpicInstall extends StoreInstall {
  EpicInstall(super.game, this.binary, this.root, super.destination);

  final String binary;
  final Directory root;
  Process? _process;
  bool _stopped = false;

  @override
  Future<Game?> run(void Function() onProgress) async {
    final app = game.epic?.app ?? '';
    if (app.isEmpty ||
        app.startsWith('-') ||
        app.contains(RegExp(r'[/\\]'))) {
      throw PlatformExceptionText('Invalid game or store.');
    }
    final grouped = Platform.isLinux;
    final process = await Process.start(
      grouped ? 'setsid' : binary,
      [
        if (grouped) binary,
        '-y',
        'install',
        app,
        '--base-path',
        destination.path,
        '--skip-dlcs',
      ],
      environment: {'LEGENDARY_CONFIG_PATH': root.path},
    );
    _process = process;
    if (_stopped) _interrupt();
    unawaited(process.stdin.close());

    Future<void> drain(Stream<List<int>> stream) async {
      await for (final line in stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
        progress.legendary(line);
        onProgress();
      }
    }

    final exitCode = process.exitCode;
    await Future.wait([drain(process.stdout), drain(process.stderr)]);
    final code = await exitCode;
    if (_stopped && code != 0) return null;
    progress.phase = 'Finishing';
    onProgress();
    if (code != 0 || progress.failure != null) {
      throw PlatformExceptionText(
        progress.failure ?? 'Epic installation failed (exit $code).',
      );
    }
    final installed = (await legendaryLibrary(root))
        .where((entry) => entry.app == app)
        .firstOrNull;
    final path = installed?.installPath;
    if (path == null || !await Directory(path).exists()) {
      throw PlatformExceptionText(
        'Legendary did not register the installation.',
      );
    }
    return game.copyWith(installed: true, epic: installed);
  }

  void _interrupt() {
    final process = _process!;
    final sent = Platform.isLinux
        ? Process.killPid(-process.pid, ProcessSignal.sigint)
        : process.kill(ProcessSignal.sigint);
    if (!sent) {
      _stopped = false;
      throw PlatformExceptionText('Could not interrupt Legendary.');
    }
  }

  @override
  Future<void> stop({required bool pause}) async {
    _stopped = true;
    if (_process != null) _interrupt();
  }

  @override
  Future<void> leave() => stop(pause: true);
}
