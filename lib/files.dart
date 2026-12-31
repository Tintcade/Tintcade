import 'dart:async';
import 'dart:convert';
import 'dart:io';

final _turns = <String, Future<void>>{};

/// Runs [work] once everything asked for [path] before is done, so that two
/// changes to a file cannot undo each other.
Future<T> inTurn<T>(String path, Future<T> Function() work) {
  final result = (_turns[path] ?? Future<void>.value()).then((_) => work());
  final done = result.then<void>((_) {}, onError: (_) {});
  _turns[path] = done;
  done.whenComplete(() {
    if (identical(_turns[path], done)) _turns.remove(path);
  });
  return result;
}

/// Writes [text] so that [file] always has either the old or the new contents.
Future<void> replaceFile(File file, String text) async {
  await file.parent.create(recursive: true);
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(text, flush: true);
  await temp.rename(file.path);
}

/// Like [Process.run], but does not leave the program behind when it takes
/// longer than [limit].
Future<ProcessResult> runFor(
  Duration limit,
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
}) async {
  final process =
      await Process.start(executable, arguments, environment: environment);
  Future<String> read(Stream<List<int>> stream) =>
      stream.transform(const Utf8Decoder(allowMalformed: true)).join();
  final out = read(process.stdout), err = read(process.stderr);
  unawaited(process.stdin.close().then((_) {}, onError: (_) {}));
  var late = false;
  final timer = Timer(limit, () {
    late = true;
    process.kill(ProcessSignal.sigkill);
  });
  final code = await process.exitCode;
  timer.cancel();
  if (late) {
    throw TimeoutException('$executable took too long', limit);
  }
  return ProcessResult(process.pid, code, await out, await err);
}
