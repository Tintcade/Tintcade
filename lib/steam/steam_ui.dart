import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A line to the interface of the running Steam client.
///
/// Steam draws its windows in an embedded browser and, when started with
/// [steamUiFlags], lets other programs on this computer talk to it. Asking
/// there means Steam uses its own sign-in, and Tintcade never sees it.
class SteamUi {
  SteamUi._(this._socket) {
    _socket.listen(
      (data) {
        final message = jsonDecode(data as String);
        if (message is Map) _waiting.remove(message['id'])?.complete(message);
      },
      onDone: _drop,
      onError: (_) => _drop(),
      cancelOnError: true,
    );
  }

  final WebSocket _socket;
  final _waiting = <int, Completer<Map>>{};
  int _next = 0;

  void _drop() {
    for (final request in _waiting.values) {
      request.completeError(const SocketException('Steam closed.'));
    }
    _waiting.clear();
  }

  /// Null when nothing answers on [port] or Steam's interface is not up yet.
  static Future<SteamUi?> connect(int port) async {
    const wait = Duration(seconds: 3);
    final client = HttpClient()..connectionTimeout = wait;
    try {
      final request = await client.get('127.0.0.1', port, '/json').timeout(wait);
      final response = await request.close().timeout(wait);
      final body = await response.transform(utf8.decoder).join().timeout(wait);
      final pages = jsonDecode(body);
      if (pages is! List) return null;
      for (final page in pages.whereType<Map>()) {
        // The one page that holds the client's state for all of its windows.
        if (page['title'] != 'SharedJSContext') continue;
        final address = Uri.tryParse('${page['webSocketDebuggerUrl']}');
        if (address == null || !address.isScheme('ws')) return null;
        return SteamUi._(
          await WebSocket.connect(
            address.replace(host: '127.0.0.1', port: port).toString(),
          ).timeout(wait),
        );
      }
      return null;
    } on Exception {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Runs [body], the inside of an async function, and returns its result.
  /// [arguments] are passed as `args`, never pasted into the code.
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final id = ++_next;
    final answer = _waiting[id] = Completer<Map>();
    _socket.add(jsonEncode({
      'id': id,
      'method': 'Runtime.evaluate',
      'params': {
        'expression': '(async (args) => {$body})(${jsonEncode(arguments)})',
        'awaitPromise': true,
        'returnByValue': true,
      },
    }));
    final Map message;
    try {
      message = await answer.future.timeout(timeout);
    } finally {
      _waiting.remove(id);
    }
    final result = message['result'];
    if (result is! Map || result['exceptionDetails'] != null) {
      throw SteamUiException('Steam did not understand the request.');
    }
    return (result['result'] as Map?)?['value'];
  }

  Future<void> close() => _socket.close();
}

class SteamUiException implements Exception {
  SteamUiException(this.message);
  final String message;
  @override
  String toString() => message;
}

List<String> steamUiFlags(int port) =>
    ['-cef-enable-debugging', '-devtools-port', '$port'];

/// The port in the command line of a running Steam browser process.
int? steamUiPortIn(List<String> arguments) {
  if (arguments.any((argument) => argument.startsWith('--type='))) return null;
  const flag = '--remote-debugging-port=';
  for (final argument in arguments) {
    if (argument.startsWith(flag)) {
      return int.tryParse(argument.substring(flag.length));
    }
  }
  return null;
}

/// Where the running Steam listens, or null when it was started without it.
int? findSteamUiPort() {
  try {
    for (final entry in Directory('/proc').listSync(followLinks: false)) {
      if (int.tryParse(entry.path.split('/').last) == null) continue;
      try {
        // Only readable for the user's own processes.
        final program = Link('${entry.path}/exe').targetSync();
        if (!program.split('/').last.startsWith('steamwebhelper')) continue;
        final port = steamUiPortIn(
          File('${entry.path}/cmdline').readAsStringSync().split('\u0000'),
        );
        if (port != null && port > 0) return port;
      } on FileSystemException {
        // Gone or not ours.
      }
    }
  } on FileSystemException {
    // No /proc.
  }
  return null;
}

/// A free port, different every time so nothing can count on it.
Future<int> pickSteamUiPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}
