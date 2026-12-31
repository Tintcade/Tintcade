import 'package:flutter/foundation.dart';

/// The last things that went wrong, for a report the user may write. It only
/// is in memory, and small.
class AppLog {
  static const _most = 120;
  static const _longest = 1500;

  final _lines = <String>[];
  bool _started = false;

  List<String> get lines => List.unmodifiable(_lines);

  void add(String text) {
    final now = DateTime.now();
    String two(int number) => '$number'.padLeft(2, '0');
    final clean = text.trim();
    if (clean.isEmpty) return;
    _lines.add(
      '${two(now.hour)}:${two(now.minute)}:${two(now.second)} '
      '${clean.length > _longest ? '${clean.substring(0, _longest)}…' : clean}',
    );
    if (_lines.length > _most) _lines.removeAt(0);
  }

  /// Listens to what Flutter and Dart report, which still happens as before.
  void start() {
    if (_started) return;
    _started = true;
    final flutter = FlutterError.onError;
    FlutterError.onError = (details) {
      final stack = '${details.stack ?? ''}'.trim().split('\n').take(8);
      add('${details.exceptionAsString()}\n${stack.join('\n')}');
      flutter?.call(details);
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      add('$error\n${'$stack'.trim().split('\n').take(8).join('\n')}');
      return platform?.call(error, stack) ?? false;
    };
  }
}

final appLog = AppLog();
