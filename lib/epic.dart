import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'achievements.dart';
import 'files.dart';
import 'paths.dart';
import 'open_files.dart';
import 'platform.dart' show PlatformExceptionText;

part 'epic/library.dart';
part 'epic/accounts.dart';
part 'epic/achievements.dart';
part 'epic/saves.dart';


String get legendaryExecutable => Platform.isLinux
    ? '${File(Platform.resolvedExecutable).parent.path}/libexec/legendary'
    : 'legendary';

String legendaryRoot() {
  final env = Platform.environment;
  final explicit = env['LEGENDARY_CONFIG_PATH']?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
  if (Platform.isWindows) {
    final appData = env['APPDATA'] ?? '$home\\AppData\\Roaming';
    return '$appData\\legendary';
  }
  if (Platform.isMacOS) {
    return '$home/Library/Application Support/legendary';
  }
  final config = env['XDG_CONFIG_HOME'] ?? '$home/.config';
  return '$config/legendary';
}

class EpicAccount {
  const EpicAccount({required this.name, required this.id});

  final String name;
  final String id;
}

class EpicEntry {
  const EpicEntry(
    this.app,
    this.title, {
    this.cover,
    this.wide,
    this.background,
    this.logo,
    this.description = '',
    this.installPath,
    this.executable,
    this.launcher = 'legendary',
    this.outdated = false,
    this.cloudSaves = false,
  });

  final String app;
  final String title;
  final String? cover, wide, background, logo, installPath, executable;
  final String description;
  final String launcher;

  /// Whether the installed version is not the latest one known.
  final bool outdated;

  /// Whether Epic can keep its saves.
  final bool cloudSaves;

  int get id {
    var hash = 5381;
    for (final byte in utf8.encode(app)) {
      hash = (hash * 33 + byte) & 0x000fffffffffffff;
    }
    return 0x100000000 + hash;
  }

  /// How much an install takes on the disk, or null when Epic does not say.
  Future<int?> size() async {
    final result = await _runLegendary(
      ['info', app, '--json'],
      timeout: const Duration(seconds: 30),
    );
    if (result.code != 0) return null;
    try {
      final info = jsonDecode(result.out);
      final manifest = info is Map ? info['manifest'] : null;
      return _int(manifest is Map ? manifest['disk_size'] : null);
    } on FormatException {
      return null;
    }
  }

  Future<void> uninstall() async {
    final result = await _runLegendary(
      ['-y', 'uninstall', app],
      timeout: const Duration(minutes: 15),
    );
    if (result.code != 0) {
      throw PlatformExceptionText('Legendary could not uninstall $title.');
    }
  }

  /// Whether the game gets the environment given to [launch].
  bool get passesEnvironment => launcher == 'legendary';

  Future<void> launch([Map<String, String> extra = const {}]) async {
    if (launcher == 'legendary') {
      await Process.start(
        legendaryExecutable,
        ['launch', app],
        environment: {'LEGENDARY_CONFIG_PATH': legendaryRoot(), ...extra},
        mode: ProcessStartMode.detached,
      );
      return;
    }
    final encoded = Uri.encodeComponent(app);
    final uri = 'com.epicgames.launcher://apps/$encoded?action=launch&silent=true';
    final opener = Platform.isWindows
        ? 'rundll32.exe'
        : Platform.isMacOS
            ? 'open'
            : 'xdg-open';
    final result = await Process.run(opener, [
      if (Platform.isWindows) 'url.dll,FileProtocolHandler',
      uri,
    ]);
    if (result.exitCode != 0) {
      throw Exception('Could not open the Epic game in its launcher.');
    }
  }
}

