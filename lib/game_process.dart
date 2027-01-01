import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'game_mode.dart';

/// A running game, independent of the page that launched it.
class GameProcess {
  GameProcess(this.exited, this.signal, {this.pid});

  /// The process that is the game, or that started it.
  final int? pid;

  final Future<void> exited;
  final Future<bool> Function(bool force) signal;

  Future<void> close({Duration patience = const Duration(seconds: 8)}) async {
    await signal(false);
    final gone = await exited
        .then((_) => true, onError: (_) => true)
        .timeout(patience, onTimeout: () => false);
    if (!gone) await signal(true);
  }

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
    }, pid: child.pid);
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
          pid: pid,
        );
      } on FileSystemException {
        // Process exited or belongs to another user.
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  throw Exception('Could not locate the running game. Check your launcher.');
}

/// The processes in [roots] and everything they started.
List<int> processTree(Iterable<int> roots) {
  final children = <int, List<int>>{};
  try {
    for (final entity in Directory('/proc').listSync()) {
      final pid = int.tryParse(entity.path.split('/').last);
      if (pid == null) continue;
      try {
        final stat = File('${entity.path}/stat').readAsStringSync();
        final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
        final parent = int.tryParse(fields[1]);
        if (parent != null) children.putIfAbsent(parent, () => []).add(pid);
      } catch (_) {}
    }
  } catch (_) {}
  final tree = <int>[];
  final queue = [...roots];
  final seen = <int>{};
  while (queue.isNotEmpty) {
    final pid = queue.removeLast();
    if (!seen.add(pid)) continue;
    tree.add(pid);
    queue.addAll(children[pid] ?? const []);
  }
  return tree;
}

bool signalProcessTree(
  Iterable<int> roots, {
  required bool force,
  bool keepRoots = false,
}) {
  var killed = false;
  for (final target in processTree(roots).reversed) {
    if (target == pid || keepRoots && roots.contains(target)) continue;
    try {
      killed |= Process.killPid(
        target,
        force ? ProcessSignal.sigkill : ProcessSignal.sigterm,
      );
    } catch (_) {}
  }
  return killed;
}

/// Reads [stream] to its end and keeps what a program said last.
Future<List<String>> lastLines(Stream<List<int>> stream) async {
  final last = <String>[];
  await for (final line in stream
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())) {
    last.add(line);
    if (last.length > 40) last.removeAt(0);
  }
  return last;
}
