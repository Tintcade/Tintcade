import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'epic.dart';
import 'game_backup.dart';
import 'game_library.dart';
import 'paths.dart';
import 'steam_deck.dart';
import 'platform.dart' show PlatformExceptionText;
import 'plugins/games.dart';
import 'speed_limit.dart';
import 'steam.dart';

part 'aurelia_install.dart';
part 'steam_job.dart';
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

  /// Shows what [other] does.
  void take(InstallProgress other) {
    received = other.received;
    total = other.total;
    fraction = other.fraction;
    speed = other.speed;
    seconds = other.seconds;
    phase = other.phase;
  }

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

enum JobKind {
  install('Installed', 'Installation complete.'),
  update('Updated', 'The update is complete.'),
  verify('Files checked', 'Its files are checked and complete.'),
  move('Moved', 'It is in its new folder now.', failed: 'Could not move it'),
  backup('Backed up', 'The backup is complete.', failed: 'Backup failed'),
  restore('Restored', 'Its files are back.', failed: 'Could not restore it');

  const JobKind(this.done, this.message, {this.failed = 'Download failed'});

  final String done;
  final String message;
  final String failed;

  /// Whether it gets something from the internet.
  bool get downloads => this == install || this == update;

  /// Whether the game is not installed before.
  bool get installs => this == install || this == restore;
}

/// What a store is asked to do with a game, and where.
class InstallJob {
  const InstallJob(
    this.kind, {
    this.folder,
    this.path,
    this.from,
    this.replace = false,
  });

  static const install = InstallJob(JobKind.install);
  static const update = InstallJob(JobKind.update);
  static const verify = InstallJob(JobKind.verify);

  final JobKind kind;

  /// The number of one of Steam's library folders.
  final int? folder;

  /// The folder an Epic game gets a folder of its own in, a backup is put in,
  /// or one of Steam's libraries that a backup goes back to.
  final String? path;

  /// The backup to restore.
  final String? from;

  /// Whether the user agreed to lose the backup that is there.
  final bool replace;
}

/// The store that has the installed copy of a game.
String? installedStore(Game game) {
  if (game.epic?.installPath != null && game.epic!.launcher == 'legendary') {
    return 'Epic';
  }
  return game.store == 'Steam' && game.steamId != null && game.installed
      ? 'Steam'
      : null;
}

List<String> installStores(Game game) => [
  if (game.store == 'Steam' && (game.steamId ?? 0) > 0) 'Steam',
  if (game.epic?.launcher == 'legendary') 'Epic',
  if (pluginGame(game)?.canInstall ?? false) game.store,
];

/// One install, handed to the launcher that owns the game.
abstract class StoreInstall {
  StoreInstall(this.game, this.destination);

  final Game game;
  final Directory destination;
  final progress = InstallProgress();

  static Future<StoreInstall> prepare(
    Game game,
    String store,
    InstallJob job,
  ) async {
    final install = job.kind == JobKind.install;
    if (job.kind.installs
        ? game.installed || !installStores(game).contains(store)
        : installedStore(game) != store) {
      throw PlatformExceptionText(
        job.kind.installs
            ? 'This game is unavailable for installation.'
            : 'This game is not installed.',
      );
    }
    if (job.kind == JobKind.backup) return BackupJob.prepare(game, job);
    if (job.kind == JobKind.restore) return RestoreJob.prepare(game, job);
    if (pluginGame(game) != null) {
      return PluginInstall.prepare(
        game,
        job.path == null ? tintcadeAppsDir() : Directory(job.path!),
      );
    }
    if (store == 'Steam') {
      if (await SteamJob.prepare(game, job) case final told?) return told;
      if (install) return SteamInstall.prepare(game);
      throw PlatformExceptionText('Open Steam and try again.');
    }
    final folder = switch (job.path) {
      final path? => Directory(path),
      _ when install => tintcadeAppsDir(),
      _ => Directory(game.epic!.installPath!).parent,
    };
    await folder.create(recursive: true);
    return EpicInstall(
      game,
      legendaryExecutable,
      Directory(legendaryRoot()),
      folder,
      kind: job.kind,
    );
  }

  /// Runs until the store is done. Returns the installed game, or null when
  /// [stop] ended it first.
  Future<Game?> run(void Function() onProgress);

  Future<void> stop({required bool pause});

  /// Tintcade is closing.
  Future<void> leave();

  /// Removes what is left of it when it was paused or failed and is not wanted
  /// any more. Stores do that by themselves.
  Future<void> discard() async {}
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
    if (steamSession) {
      await steamClient.launchGame(
        game.steamId!,
        source: steamSourceExisting,
        url: 'steam://install/${game.steamId}',
      );
      throw PlatformExceptionText('Steam asks where to install this game.');
    }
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
  EpicInstall(
    super.game,
    this.binary,
    this.root,
    super.destination, {
    this.kind = JobKind.install,
  });

  final JobKind kind;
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
    // Legendary has no limit of its own.
    final limiter = epicSpeedLimit > 0 && kind != JobKind.move
        ? await SpeedLimiter.start(() => epicSpeedLimit)
        : null;
    try {
      return await _run(app, grouped, limiter, onProgress);
    } finally {
      unawaited(limiter?.close());
    }
  }

  Future<Game?> _run(
    String app,
    bool grouped,
    SpeedLimiter? limiter,
    void Function() onProgress,
  ) async {
    final process = await Process.start(
      grouped ? 'setsid' : binary,
      [
        if (grouped) binary,
        '-y',
        ...switch (kind) {
          JobKind.install => [
              'install',
              app,
              '--base-path',
              destination.path,
              '--skip-dlcs',
            ],
          JobKind.update => ['update', app, '--skip-dlcs'],
          // Checks everything, and gets again what is not as it should be.
          JobKind.verify => ['repair', app, '--skip-dlcs'],
          JobKind.move => ['move', app, destination.path],
          JobKind.backup || JobKind.restore =>
            throw PlatformExceptionText('Only for games of Steam.'),
        },
      ],
      environment: {
        'LEGENDARY_CONFIG_PATH': root.path,
        ...?limiter?.environment,
      },
    );
    _process = process;
    if (_stopped) _interrupt();
    unawaited(process.stdin.close());
    if (kind == JobKind.move) progress.phase = 'Moving';
    if (kind == JobKind.verify) progress.phase = 'Checking files';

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
        progress.failure ??
            (kind == JobKind.move
                ? 'Legendary could not move the game.'
                : 'Epic installation failed (exit $code).'),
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
    return game.copyWith(
      installed: true,
      outdated: installed!.outdated,
      epic: installed,
    );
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
    if (kind == JobKind.move) {
      // Half of the files would be in each folder.
      throw PlatformExceptionText('Wait until the game is moved.');
    }
    _stopped = true;
    if (_process != null) _interrupt();
  }

  @override
  Future<void> leave() async {
    // A move goes on without Tintcade.
    if (kind != JobKind.move) await stop(pause: true);
  }
}
