part of 'store_install.dart';

/// Has the running Steam install, update, check or move a game. That needs
/// neither its window nor its browser.
class SteamJob extends StoreInstall {
  SteamJob(
    super.game,
    super.destination,
    this.job, {
    SteamApps? apps,
    this.finished = recordSteamInstall,
    this.interval = const Duration(seconds: 1),
    this.settle = const Duration(seconds: 6),
    this.patience = const Duration(minutes: 2),
  }) : _apps = apps ?? steamApps;

  /// Null when Steam cannot be told, as with one that changed too much.
  static Future<SteamJob?> prepare(Game game, InstallJob job) async {
    final downloads = await steamApps.downloads();
    if (downloads == null || downloads.folders.isEmpty) return null;
    final folder = job.folder ??
        (await steamApps.status(game.steamId!))?.folder ??
        downloads.folders.first.index;
    final place = downloads.folders
            .where((entry) => entry.index == folder)
            .firstOrNull ??
        downloads.folders.first;
    return SteamJob(
      game,
      Directory(place.path),
      InstallJob(job.kind, folder: place.index),
    );
  }

  final InstallJob job;
  final SteamApps _apps;
  final Future<InstalledSteamGame> Function(int appid, Directory library)
      finished;
  final Duration interval;

  /// How long Steam may take to begin with what it was told. Until then being
  /// ready does not mean that it is done.
  final Duration settle;
  final Duration patience;
  bool _stopped = false;

  int get _appid => game.steamId!;

  Future<void> _begin(SteamAppStatus now) => switch (job.kind) {
        // Steam knows the game already when this goes on with a paused one.
        JobKind.install when now.state <= 1 =>
          _apps.install(_appid, job.folder!),
        JobKind.install || JobKind.update => _apps.update(_appid),
        JobKind.verify => _apps.validate(_appid),
        JobKind.move => _apps.move(_appid, job.folder!),
        JobKind.backup || JobKind.restore => throw StateError('no Steam job'),
      };

  Future<SteamAppStatus> _status() async {
    final now = await _apps.status(_appid);
    if (now == null) {
      throw PlatformExceptionText('Steam was closed before it finished.');
    }
    return now;
  }

  @override
  Future<Game?> run(void Function() onProgress) async {
    var now = await _status();
    if (_stopped) return null;
    if (job.kind != JobKind.install || !SteamAppState.ready(now.state)) {
      await _begin(now);
    }
    final since = Stopwatch()..start();
    var received = 0;
    final receiving = Stopwatch()..start();
    var seen = job.kind == JobKind.install && SteamAppState.ready(now.state);
    while (!_stopped) {
      now = await _status();
      if (_stopped) break;
      final moving = now.toMove > 0;
      final working = moving ||
          SteamAppState.busy(now.state) ||
          now.state & SteamAppState.updateRequired != 0;
      seen |= working;
      if (!working && (seen || since.elapsed > settle)) {
        final there = job.kind != JobKind.move || now.folder == job.folder;
        if (there && SteamAppState.ready(now.state)) return _done();
        if (seen || since.elapsed > patience) {
          throw PlatformExceptionText(switch (job.kind) {
            JobKind.move => 'Steam did not move the game.',
            _ when seen => 'It was cancelled in Steam.',
            _ => 'Steam did not start it.',
          });
        }
      }
      // Steam counts in big steps, so the speed is that since the last one.
      if (now.received != received) {
        final seconds = receiving.elapsedMilliseconds / 1000;
        progress.speed = received > 0 && now.received > received && seconds > 0
            ? (now.received - received) / seconds / _mib
            : 0;
        received = now.received;
        receiving.reset();
      } else if (receiving.elapsed > const Duration(seconds: 5)) {
        progress.speed = 0;
      }
      _show(now);
      onProgress();
      await Future<void>.delayed(interval);
    }
    return null;
  }

  Future<Game> _done() async {
    final entry = await finished(_appid, destination);
    return game.copyWith(
      installed: true,
      outdated: false,
      installPath: entry.installPath,
    );
  }

  void _show(SteamAppStatus now) {
    bool on(int bit) => now.state & bit != 0;
    final writing = on(SteamAppState.staging) || on(SteamAppState.committing);
    final checking = on(SteamAppState.validating);
    final (done, all) = now.toMove > 0
        ? (now.moved, now.toMove)
        : checking
            ? (0, 0)
            : writing && now.received >= now.toReceive
                ? (now.written, now.toWrite)
                : (now.received, now.toReceive);
    progress
      ..received = done
      ..total = all
      ..fraction = all > 0 ? (done / all).clamp(0, 1) : null
      ..seconds = progress.speed > 0 && done < all
          ? ((all - done) / _mib / progress.speed).round()
          : null
      ..phase = now.toMove > 0 || job.kind == JobKind.move
          ? 'Moving'
          : checking
              ? 'Checking files'
              : on(SteamAppState.committing)
                  ? 'Finishing'
                  : on(SteamAppState.downloading)
                      ? 'Downloading'
                      : on(SteamAppState.staging)
                          ? 'Installing'
                          : on(SteamAppState.updatePaused)
                              ? 'Paused in Steam'
                              : SteamAppState.busy(now.state)
                                  ? 'Preparing'
                                  : 'Queued in Steam';
  }

  @override
  Future<void> stop({required bool pause}) async {
    switch (job.kind) {
      case JobKind.move:
        await _apps.stopMoving(_appid);
      case JobKind.verify:
        await _apps.stopValidating(_appid);
      case JobKind.install when !pause:
        await _apps.uninstall(_appid);
      case JobKind.install || JobKind.update:
        // Steam goes on with the next thing it is told.
        await _apps.setDownloading(false);
      case JobKind.backup || JobKind.restore:
        break;
    }
    _stopped = true;
  }

  // Steam carries on by itself.
  @override
  Future<void> leave() async => _stopped = true;
}
