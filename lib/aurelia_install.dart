part of 'store_install.dart';

/// Installs a Steam game without Steam's own interface.
class AureliaInstall extends StoreInstall {
  AureliaInstall(
    super.game,
    super.destination, {
    required this.aurelia,
    this.linux = false,
    this.finished = startSteamSilently,
  });

  static Future<AureliaInstall> prepare(Game game, Directory library) async {
    final root = await currentSteamRoot();
    if (root == null) throw PlatformExceptionText('Steam was not found.');
    final aurelia = await aureliaForSteam(root);
    final info = await steamAppInfo(root, game.steamId!);
    final config = File('$root/config/config.vdf');
    final tools = steamCompatTools(
      await config.exists() ? await config.readAsString() : '',
      game.steamId!,
    );
    return AureliaInstall(
      game,
      library,
      aurelia: aurelia,
      // As Steam does, unless a Proton version was picked for this game.
      linux: info?.linux == true && tools.game == null,
    );
  }

  final AureliaCommand aurelia;

  /// Whether to get the Linux build; otherwise Aurelia picks.
  final bool linux;

  /// Steam had to close to take note of the game.
  final Future<void> Function() finished;
  Process? _process;
  bool _stopped = false;

  int get _appid => game.steamId!;

  @override
  Future<Game?> run(void Function() onProgress) async {
    final process = await Process.start(
      aurelia.binary,
      [
        'install',
        '$_appid',
        '--json',
        '--restart-steam',
        '--library',
        destination.path,
        if (linux) ...['--platform', 'linux'],
      ],
      environment: aurelia.environment,
    );
    _process = process;
    if (_stopped) process.kill(ProcessSignal.sigint);
    var last = '';
    Future<void> read(Stream<List<int>> stream) async {
      await for (final line in stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
        if (progress.aurelia(line)) {
          onProgress();
        } else if (aureliaErrorText(line) case final error?) {
          last = error;
        }
      }
    }

    await Future.wait([read(process.stdout), read(process.stderr)]);
    final code = await process.exitCode;
    _process = null;
    await finished();
    if (_stopped) return null;
    if (code != 0) {
      throw PlatformExceptionText(
        last.isEmpty ? 'Steam installation failed (exit $code).' : last,
      );
    }
    final entry = await recordSteamInstall(_appid, destination);
    return game.copyWith(installed: true, installPath: entry.installPath);
  }

  @override
  Future<void> stop({required bool pause}) async {
    _stopped = true;
    final process = _process;
    if (process != null) {
      process.kill(ProcessSignal.sigint);
      await process.exitCode.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return process.exitCode;
        },
      );
    }
    if (pause) return;
    await Process.run(
      aurelia.binary,
      ['install', 'forget', '$_appid', '--delete-files', '--json'],
      environment: aurelia.environment,
    );
  }

  @override
  Future<void> leave() => stop(pause: true);
}
