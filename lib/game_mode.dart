import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'paths.dart';

List<String>? gameModeInstaller(bool Function(String) exists) {
  const pkexec = '/usr/bin/pkexec';
  if (!exists(pkexec)) return null;
  const commands = [
    ['/usr/bin/pacman', '-S', '--needed', '--noconfirm', 'gamemode'],
    ['/usr/bin/apt-get', 'install', '-y', '--no-remove', 'gamemode'],
    ['/usr/bin/dnf', 'install', '-y', 'gamemode'],
    ['/usr/bin/zypper', '--non-interactive', 'install', 'gamemode'],
  ];
  for (final command in commands) {
    if (exists(command.first)) {
      return [pkexec, '--disable-internal-agent', ...command];
    }
  }
  return null;
}

class GameMode {
  static const _runner = '/usr/bin/gamemoderun';
  static bool get available => Platform.isLinux && File(_runner).existsSync();

  static Future<bool> setup(void Function() onInstalling) async {
    if (!Platform.isLinux || available) return true;
    final marker = File('${configDir().path}/gamemode-setup');
    try {
      if (await marker.exists()) return true;
      final command = gameModeInstaller((path) => File(path).existsSync());
      if (command == null) return false;
      await marker.create(recursive: true, exclusive: true);
      onInstalling();
      final result = await Process.run(
        command.first,
        command.skip(1).toList(),
        workingDirectory: '/',
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      return result.exitCode == 0 && available;
    } on IOException {
      return false;
    }
  }

  static Future<Process> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    if (available && executable.startsWith('/')) {
      try {
        return await Process.start(
          _runner,
          [executable, ...arguments],
          workingDirectory: workingDirectory,
          environment: {...?environment, 'GAMEMODERUNEXEC': ''},
        );
      } on ProcessException {
      }
    }
    final child = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    unawaited(register(child.pid));
    return child;
  }

  static Future<void> register(int pid) async {
    if (!available) return;
    try {
      await Isolate.run(() {
        final lib = DynamicLibrary.open('libgamemode.so.0');
        final start = lib
            .lookupFunction<Int32 Function(Int32), int Function(int)>(
              'real_gamemode_request_start_for',
            );
        start(pid);
      });
    } on ArgumentError {
    }
  }
}
