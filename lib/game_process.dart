import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'game_mode.dart';

/// A running game, independent of the page that launched it.
class GameProcess {
  GameProcess(this.exited, this.signal);

  final Future<void> exited;
  final Future<bool> Function(bool force) signal;

  factory GameProcess.child(Process child) {
    unawaited(child.stdout.drain<void>());
    unawaited(child.stderr.drain<void>());
    return GameProcess(child.exitCode.then((_) {}), (force) async {
      if (Platform.isWindows && !force) {
        final result = await Process.run('taskkill', [
          '/PID',
          child.pid.toString(),
        ]);
        return result.exitCode == 0;
      }
      return child.kill(force ? ProcessSignal.sigkill : ProcessSignal.sigterm);
    });
  }
}

Future<GameProcess> followGameImage(
  String path,
  Future<void> Function() launch,
) async {
  final image = await File(path).resolveSymbolicLinks();
  final proc = Directory('/proc');
  Future<String?> identity(int pid) async {
    try {
      final stat = await File('/proc/$pid/stat').readAsString();
      final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
      return fields.first == 'Z' ? null : fields[19];
    } on FileSystemException {
      return null;
    }
  }

  final existing = <String>{};
  await for (final entry in proc.list()) {
    final pid = int.tryParse(
      entry.uri.pathSegments.where((p) => p.isNotEmpty).last,
    );
    if (pid != null) existing.add('$pid:${await identity(pid)}');
  }
  await launch();
  final elapsed = Stopwatch()..start();
  final wine = image.toLowerCase().endsWith('.exe');
  while (elapsed.elapsed < const Duration(seconds: 90)) {
    await for (final entry in proc.list()) {
      final pid = int.tryParse(
        entry.uri.pathSegments.where((p) => p.isNotEmpty).last,
      );
      if (pid == null) continue;
      final start = await identity(pid);
      if (start == null || existing.contains('$pid:$start')) continue;
      try {
        var matches = await Link('/proc/$pid/exe').target() == image;
        if (!matches && wine) {
          final maps = await File('/proc/$pid/maps')
              .readAsString(encoding: latin1);
          matches = const LineSplitter()
              .convert(maps)
              .any((line) => line.endsWith(' $image'));
        }
        if (!matches || await identity(pid) != start) continue;
        Future<void> watch() async {
          while (await identity(pid) == start) {
            await Future<void>.delayed(const Duration(milliseconds: 350));
          }
        }

        unawaited(GameMode.register(pid));
        return GameProcess(
          watch(),
          (force) async =>
              await identity(pid) == start &&
              Process.killPid(
                pid,
                force ? ProcessSignal.sigkill : ProcessSignal.sigterm,
              ),
        );
      } on FileSystemException {
        // Process exited or belongs to another user.
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  throw Exception('Could not locate the running game. Check your launcher.');
}
