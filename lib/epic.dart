import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'achievements.dart';
import 'paths.dart';
import 'platform.dart' show PlatformExceptionText;

part 'epic/library.dart';
part 'epic/accounts.dart';
part 'epic/achievements.dart';


String get _legendaryExecutable => Platform.isLinux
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
  });

  final String app;
  final String title;
  final String? cover, wide, background, logo, installPath, executable;
  final String description;
  final String launcher;

  int get id {
    var hash = 5381;
    for (final byte in utf8.encode(app)) {
      hash = (hash * 33 + byte) & 0x000fffffffffffff;
    }
    return 0x100000000 + hash;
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

  Future<void> launch() async {
    if (launcher == 'legendary') {
      await Process.start(
        _legendaryExecutable,
        ['launch', app],
        environment: {'LEGENDARY_CONFIG_PATH': legendaryRoot()},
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

