import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'epic.dart';
import 'game_library.dart';
import 'paths.dart';
import 'platform.dart' show PlatformExceptionText;
import 'steam.dart';

const _mib = 1024 * 1024;

class InstallProgress {
  int received = 0;
  int total = 0;
  double? fraction;
  double speed = 0;
  int? seconds;
  String phase = 'Preparing';
  String? failure;
  int? installedApp;

  void aurelia(String line) {
    line = line.trim();
    if (!line.startsWith('{')) return;
    dynamic event;
    try {
      event = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (event is! Map) return;
    switch (event['event']) {
      case 'progress':
        phase = switch (event['state']) {
          'moving' => 'Moving files',
          'verifying' => 'Verifying',
          'queued' => 'Preparing',
          _ => 'Downloading',
        };
        int? number(String key) =>
            (event[key] is num) ? (event[key] as num).toInt() : null;
        received = number('bytes_downloaded') ?? received;
        total = number('total_bytes') ?? total;
        speed = (number('speed_bps') ?? 0) / _mib;
        seconds = number('eta_seconds');
        if (total > 0) fraction = (received / total).clamp(0, 1);
      case 'result':
        if (event['status'] == 'installed' && event['app_id'] is int) {
          installedApp = event['app_id'];
        }
      case 'error':
        failure = aureliaErrorText(line) ?? failure;
    }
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

/// One launcher invocation, bound to the same account directory for control commands.
class StoreInstall {
  StoreInstall(this.game, this.store, this.binary, this.root, this.destination);

  final Game game;
  final String store;
  final String binary;
  final Directory root;
  final Directory destination;
  bool get steam => store == 'Steam';
  String get app => steam ? game.steamId.toString() : game.epic!.app;
  final progress = InstallProgress();
  Process? _process;

  static Future<StoreInstall> prepare(Game game, String store) async {
    if (game.installed || !installStores(game).contains(store)) {
      throw PlatformExceptionText('This game is unavailable for installation.');
    }
    if (store == 'Steam') {
      final account = await activeAureliaDirectory();
      final binary = await integratedSteam.ensureBinary();
      final library = await aureliaLibrary(account);
      return StoreInstall(game, store, binary, account, library);
    }
    final folder = tintcadeAppsDir();
    await folder.create(recursive: true);
    return StoreInstall(
      game,
      store,
      legendaryExecutable,
      Directory(legendaryRoot()),
      folder,
    );
  }

  Map<String, String> get _environment => {
    ...Platform.environment,
    if (steam)
      'AURELIA_CONFIG_DIR': root.path
    else
      'LEGENDARY_CONFIG_PATH': root.path,
  }..remove('AURELIA_NO_DAEMON');

  Future<String> _control(String action) async {
    final result = await Process.run(
      binary,
      ['install', action, if (action != 'list') app, '--json'],
      environment: _environment,
      includeParentEnvironment: false,
    ).timeout(const Duration(seconds: 15));
    if (result.exitCode != 0) {
      throw PlatformExceptionText(
        aureliaErrorText(result.stderr as String) ??
            aureliaErrorText(result.stdout as String) ??
            'Aurelia could not $action this download.',
      );
    }
    return result.stdout as String;
  }

  Future<bool> _resumeSteam() async {
    final entries = jsonDecode(await _control('list'));
    for (final entry in (entries as List).whereType<Map>()) {
      if (entry['app_id'] != game.steamId) continue;
      if (entry['state'] == 'running') {
        throw PlatformExceptionText('Aurelia is already installing this game.');
      }
      return true;
    }
    return false;
  }

  Future<Process> start() async {
    if (!installStores(game).contains(store) ||
        game.installed ||
        app.isEmpty ||
        app.startsWith('-') ||
        app.contains(RegExp(r'[/\\]'))) {
      throw PlatformExceptionText('Invalid game or store.');
    }
    final args = steam
        ? ['install', if (await _resumeSteam()) 'resume', app, '--json']
        : [
            '-y',
            'install',
            app,
            '--base-path',
            destination.path,
            '--skip-dlcs',
          ];
    final grouped = !steam && Platform.isLinux;
    final process = await Process.start(
      grouped ? 'setsid' : binary,
      [if (grouped) binary, ...args],
      environment: _environment,
      includeParentEnvironment: false,
    );
    _process = process;
    return process;
  }

  Future<void> stop({required bool pause}) async {
    if (steam) {
      final result = await _control(pause ? 'pause' : 'stop');
      final event = jsonDecode(result);
      if (event['event'] != (pause ? 'pausing' : 'stopping') ||
          event['app_id'] != game.steamId) {
        throw PlatformExceptionText(
          'Aurelia is still preparing the download. Try again.',
        );
      }
    } else {
      final process = _process!;
      final sent = Platform.isLinux
          ? Process.killPid(-process.pid, ProcessSignal.sigint)
          : process.kill(ProcessSignal.sigint);
      if (!sent) throw PlatformExceptionText('Could not interrupt Legendary.');
    }
  }

  Future<Game> verify(int code) async {
    if (code != 0 || progress.failure != null) {
      throw PlatformExceptionText(
        progress.failure ?? '$store installation failed (exit $code).',
      );
    }
    if (steam) {
      if (progress.installedApp != game.steamId) {
        throw PlatformExceptionText('Aurelia did not confirm installation.');
      }
      final entry = await recordSteamInstall(game.steamId!, destination);
      return game.copyWith(installed: true, installPath: entry.installPath);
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
}
