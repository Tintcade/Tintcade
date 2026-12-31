import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../game_process.dart' show signalProcessTree;
import '../platform.dart' show PlatformExceptionText;

class _Call {
  _Call(this.limit, this.onProgress);

  final Duration limit;
  final void Function(double? fraction, String text)? onProgress;
  final done = Completer<Object?>();
  Timer? timer;
}

/// A plugin's program while it is needed. Questions and answers are lines of
/// JSON; whatever it does, the worst that comes of it is an error.
class PluginProcess {
  PluginProcess({
    required this.name,
    required this.program,
    required this.folder,
    this.environment = const {},
    this.idle = const Duration(seconds: 6),
    this.lineLimit = 4 * 1024 * 1024,
    this.totalLimit = 64 * 1024 * 1024,
  });

  final String name;
  final String program;
  final String folder;
  final Map<String, String> environment;

  /// How long it may stay without anything to do.
  final Duration idle;
  final int lineLimit;
  final int totalLimit;

  Process? _process;
  Future<Process>? _starting;
  Timer? _rest;
  final _calls = <int, _Call>{};
  final _line = BytesBuilder(copy: false);
  int _next = 1;
  int _read = 0;
  String _said = '';

  bool get running => _process != null;

  /// Asks the program something. An answer has to come within [limit], and
  /// when it tells how far it is, the next word of it.
  Future<Object?> call(
    String method,
    Map<String, Object?> params, {
    Duration limit = const Duration(seconds: 10),
    void Function(double? fraction, String text)? onProgress,
  }) async {
    _rest?.cancel();
    final id = _next++;
    final call = _calls[id] = _Call(limit, onProgress);
    // Someone is told below, also when it fails before that.
    call.done.future.ignore();
    try {
      final process = await (_starting ??= _start());
      if (!call.done.isCompleted) {
        _wait(call);
        process.stdin.writeln(
          jsonEncode({'id': id, 'method': method, 'params': params}),
        );
      }
      return await call.done.future;
    } finally {
      call.timer?.cancel();
      _calls.remove(id);
      if (_calls.isEmpty && _process != null) {
        _rest = Timer(idle, () => unawaited(close()));
      }
    }
  }

  Future<Process> _start() async {
    _read = 0;
    _said = '';
    _line.clear();
    final Process process;
    try {
      process = await Process.start(
        program,
        const [],
        workingDirectory: folder,
        environment: {
          ...environment,
          'TINTCADE_API': '1',
          // Its folder has to stay as it was allowed.
          'PYTHONDONTWRITEBYTECODE': '1',
        },
      );
    } on ProcessException catch (error) {
      _starting = null;
      throw PlatformExceptionText('$name could not start: ${error.message}');
    }
    _process = process;
    process.stdin.done.ignore();
    process.stdout.listen(
      (data) => _hear(process, data),
      onError: (_) {},
      cancelOnError: false,
    );
    process.stderr.listen((data) {
      if (data.length > 2000) data = data.sublist(data.length - 2000);
      final said = _said + utf8.decode(data, allowMalformed: true);
      _said = said.length > 2000 ? said.substring(said.length - 2000) : said;
    }, onError: (_) {});
    unawaited(process.exitCode.then((code) async {
      // What it said last may still be on its way.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (!identical(_process, process)) return;
      final last = _said.trim().split('\n').last.trim();
      _gone(
        '$name stopped'
        '${last.isEmpty ? ' (code $code).' : ': ${_short(last)}'}',
      );
    }));
    return process;
  }

  static String _short(String text) =>
      text.length > 300 ? '${text.substring(0, 300)}…' : text;

  void _wait(_Call call) {
    call.timer?.cancel();
    call.timer = Timer(call.limit, () => _end('$name did not answer in time.'));
  }

  void _hear(Process process, List<int> data) {
    if (!identical(process, _process)) return;
    _read += data.length;
    if (_read > totalLimit) return _end('$name sent too much.');
    var from = 0;
    while (true) {
      final end = data.indexOf(10, from);
      final part = Uint8List.fromList(
        data.sublist(from, end < 0 ? data.length : end),
      );
      if (_line.length + part.length > lineLimit) {
        return _end('$name sent too much.');
      }
      _line.add(part);
      if (end < 0) return;
      _answer(_line.takeBytes());
      from = end + 1;
    }
  }

  void _answer(Uint8List line) {
    final Object? raw;
    try {
      raw = jsonDecode(utf8.decode(line, allowMalformed: true));
    } on FormatException {
      // Something it printed for itself.
      return;
    }
    if (raw is! Map) return;
    final call = _calls[raw['id']];
    if (call == null || call.done.isCompleted) return;
    if (raw['error'] case final error?) {
      call.done.completeError(PlatformExceptionText('$name: ${_short('$error')}'));
    } else if (raw.containsKey('progress')) {
      _wait(call);
      final fraction = raw['progress'];
      final text = raw['text'];
      call.onProgress?.call(
        fraction is num && fraction.isFinite
            ? fraction.toDouble().clamp(0, 1)
            : null,
        text is String ? _short(text) : '',
      );
    } else {
      call.done.complete(raw['result']);
    }
  }

  void _end(String why) {
    final process = _process;
    _gone(why);
    if (process != null) signalProcessTree([process.pid], force: true);
  }

  void _gone(String why) {
    _process = null;
    _starting = null;
    _rest?.cancel();
    for (final call in _calls.values.toList()) {
      if (!call.done.isCompleted) {
        call.done.completeError(PlatformExceptionText(why));
      }
    }
  }

  /// Lets it finish by itself, for a moment.
  Future<void> close() async {
    final process = _process;
    if (process == null) return;
    _gone('$name was closed.');
    unawaited(process.stdin.close().then((_) {}, onError: (_) {}));
    await process.exitCode.timeout(const Duration(seconds: 2), onTimeout: () {
      signalProcessTree([process.pid], force: true);
      return -1;
    });
  }

  /// Ends it and what it started right away.
  void kill() => _end('$name was stopped.');
}
