import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// How fast Epic downloads may be, in kilobits a second as Steam counts too. 0
/// is as fast as possible.
int epicSpeedLimit = 0;

/// Lets a program download only so fast, for one that cannot do it itself. It
/// is a proxy on this computer that only that program knows the password of.
/// What is encrypted stays that way.
class SpeedLimiter {
  SpeedLimiter._(this._server, this._limit) {
    _server.listen((client) => unawaited(_serve(client)));
  }

  /// [limit] is asked all the time, so a change counts at once.
  static Future<SpeedLimiter> start(int Function() limit) async =>
      SpeedLimiter._(
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
        limit,
      );

  final ServerSocket _server;
  final int Function() _limit;
  final _open = <Socket>{};
  final _password = _random();

  /// When what was let through so far is due.
  final _clock = Stopwatch()..start();
  var _due = 0.0;

  static String _random() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 24; i++) random.nextInt(16).toRadixString(16),
    ].join();
  }

  /// For the environment of the program.
  Map<String, String> get environment {
    final address = 'http://tintcade:$_password@127.0.0.1:${_server.port}';
    return {
      for (final name in ['http_proxy', 'https_proxy', 'all_proxy']) ...{
        name: address,
        name.toUpperCase(): address,
      },
      'no_proxy': '',
      'NO_PROXY': '',
    };
  }

  Future<void> close() async {
    await _server.close();
    for (final socket in _open.toList()) {
      socket.destroy();
    }
  }

  /// Waits until [bytes] more fit into the limit.
  Future<void> _take(int bytes) async {
    final limit = _limit();
    if (limit <= 0) return;
    final now = _clock.elapsedMicroseconds / 1e6;
    _due = max(_due, now) + bytes / (limit * 125);
    final wait = _due - now;
    if (wait > .02) {
      await Future<void>.delayed(
        Duration(microseconds: (wait * 1e6).round()),
      );
    }
  }

  void _keep(Socket socket) {
    _open.add(socket);
    // A connection that ends early is noticed where it is read.
    socket.done.whenComplete(() => _open.remove(socket)).ignore();
  }

  Future<void> _serve(Socket client) async {
    _keep(client);
    Socket? site;
    final input = StreamIterator(client);
    try {
      final head = BytesBuilder();
      var end = -1;
      while (end < 0) {
        if (head.length > 65536 || !await input.moveNext()) return;
        head.add(input.current);
        end = _headEnd(head.toBytes());
      }
      final bytes = head.takeBytes();
      final lines = latin1.decode(bytes.sublist(0, end)).split('\r\n');
      final rest = bytes.sublist(end + 4);
      final request = lines.first.split(' ');
      final password = 'basic '
          '${base64Encode(utf8.encode('tintcade:$_password'))}';
      final known = lines.any((line) {
        final colon = line.indexOf(':');
        return colon > 0 &&
            line.substring(0, colon).toLowerCase() == 'proxy-authorization' &&
            line.substring(colon + 1).trim().toLowerCase() ==
                password.toLowerCase();
      });
      if (!known || request.length != 3) {
        client.write('HTTP/1.1 407 Proxy Authentication Required\r\n'
            'Proxy-Authenticate: Basic realm="Tintcade"\r\n'
            'Content-Length: 0\r\nConnection: close\r\n\r\n');
        await client.flush();
        return;
      }
      final tunnel = request[0] == 'CONNECT';
      final url = Uri.parse(tunnel ? 'https://${request[1]}' : request[1]);
      if (url.host.isEmpty) return;
      site = await Socket.connect(
        url.host,
        url.port,
        timeout: const Duration(seconds: 20),
      );
      _keep(site);
      if (tunnel) {
        client.write('HTTP/1.1 200 Connection established\r\n\r\n');
      } else {
        // One request for each connection, since only its head is read here.
        final path = '${url.path.isEmpty ? '/' : url.path}'
            '${url.hasQuery ? '?${url.query}' : ''}';
        site.write([
          '${request[0]} $path HTTP/1.1',
          for (final line in lines.skip(1))
            if (!RegExp('^(proxy-|connection:)', caseSensitive: false)
                .hasMatch(line))
              line,
          'Connection: close',
          '\r\n',
        ].join('\r\n'));
      }
      if (rest.isNotEmpty) site.add(rest);
      final up = _send(input, site);
      await _receive(site, client);
      up.ignore();
    } catch (_) {
      // The program sees that the connection ended, and tries again.
    } finally {
      client.destroy();
      site?.destroy();
      unawaited(input.cancel());
    }
  }

  static int _headEnd(Uint8List bytes) {
    for (var i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  static Future<void> _send(StreamIterator<Uint8List> from, Socket to) async {
    while (await from.moveNext()) {
      to.add(from.current);
      await to.flush();
    }
  }

  /// Nothing more is read while it waits, so the other side slows down too.
  Future<void> _receive(Socket from, Socket to) async {
    await for (final part in from) {
      await _take(part.length);
      to.add(part);
      await to.flush();
    }
  }
}
