part of '../steam.dart';

/// Where servers are looked for.
enum ServerList {
  internet('Search'),
  favorites('Favorites'),
  history('Played before'),
  lan('This network');

  const ServerList(this.label);

  final String label;
}

/// A server of a game, as it answered itself.
typedef GameServer = ({
  /// The IP address and port players connect to.
  String address,
  int queryPort,
  int ping,
  int appid,
  int players,
  int most,
  int bots,
  bool password,
  bool secure,
  String map,
  String name,
});

/// Looks for servers of the game [appid] until the subscription is cancelled.
typedef FindServers = Stream<GameServer> Function(
  ServerList list,
  int appid, {
  Map<String, String> filters,
  int most,
});

/// A line of linux/runner/steam_servers.cc, or null for anything else.
GameServer? parseGameServer(String line) {
  final parts = line.split('\t');
  if (parts.length != 13 || parts[0] != 'server') return null;
  final numbers = [for (final part in parts.sublist(2, 11)) int.tryParse(part)];
  if (numbers.contains(null)) return null;
  final [port, query, ping, app, players, most, bots, password, secure] =
      numbers.nonNulls.toList();
  return (
    address: '${parts[1]}:$port',
    queryPort: query,
    ping: ping,
    appid: app,
    players: players,
    most: most,
    bots: bots,
    password: password == 1,
    secure: secure == 1,
    map: parts[11].trim(),
    name: parts[12].trim().isEmpty ? '${parts[1]}:$port' : parts[12].trim(),
  );
}

String? _serversExecutable() {
  final overlay = _overlayExecutable();
  if (overlay == null) return null;
  final path = '${File(overlay).parent.path}/tintcade-servers';
  return File(path).existsSync() ? path : null;
}

/// Has the running Steam list servers. The program that asks it ends with the
/// list, or as soon as nobody listens.
Stream<GameServer> steamServers(
  ServerList list,
  int appid, {
  Map<String, String> filters = const {},
  int most = 300,
}) {
  Process? process;
  var over = false;
  late final StreamController<GameServer> out;
  void end() {
    over = true;
    // It ends when its input does.
    unawaited(process?.stdin.close().then((_) {}, onError: (_) {}));
  }

  Future<void> run() async {
    try {
      final executable = _serversExecutable();
      final root = await _currentSteamRoot();
      if (executable == null || root == null) {
        throw PlatformExceptionText('Steam was not found.');
      }
      if (over) return;
      final started = process = await Process.start(executable, [
        root,
        list.name,
        '$appid',
        '$most',
        for (final MapEntry(:key, :value) in filters.entries) ...[key, value],
      ]);
      unawaited(started.stdin.done.then((_) {}, onError: (_) {}));
      unawaited(started.stderr.drain<void>());
      if (over) end();
      var done = false;
      await for (final line in started.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
        done |= line == 'done';
        final server = parseGameServer(line);
        if (server != null && !over) out.add(server);
      }
      if (!done && !over) {
        throw PlatformExceptionText(
          'Steam did not answer. Open Steam and try again.',
        );
      }
    } catch (error, stack) {
      if (!over) out.addError(error, stack);
    } finally {
      if (!out.isClosed) unawaited(out.close());
    }
  }

  out = StreamController(onListen: () => unawaited(run()), onCancel: end);
  return out.stream;
}

final _withServers = <int, Future<bool>>{};

/// Whether [appid] has servers of the kind Steam lists. Steam is asked once.
Future<bool> hasGameServers(int appid, {FindServers find = steamServers}) =>
    _withServers[appid] ??= () async {
      try {
        return !await find(ServerList.internet, appid, most: 1).isEmpty;
      } catch (_) {
        // Steam may be there the next time.
        unawaited(Future(() => _withServers.remove(appid)));
        return false;
      }
    }();

/// "host:port" as typed by the user, or null when it is not an address. Without
/// a port it is the usual one.
String? serverAddress(String text) {
  final match = RegExp(r'^([A-Za-z0-9](?:[A-Za-z0-9.-]{0,252}[A-Za-z0-9])?)(?::(\d{1,5}))?$')
      .firstMatch(text.trim());
  if (match == null) return null;
  final port = int.parse(match[2] ?? '27015');
  return port > 0 && port < 65536 ? '${match[1]}:$port' : null;
}

/// The address that makes Steam start the game of a server and connect to it.
String serverUrl(String address, {String password = ''}) =>
    'steam://connect/$address'
    '${password.isEmpty ? '' : '/${Uri.encodeComponent(password)}'}';

/// The answer to A2S_INFO, Valve's public protocol for servers, or null.
GameServer? parseServerInfo(Uint8List bytes, String host, int port, int ping) {
  if (bytes.length < 6 || bytes[4] != 0x49) return null;
  final data = ByteData.sublistView(bytes);
  var at = 6;
  String text() {
    final end = bytes.indexOf(0, at);
    if (end < 0) throw RangeError('text');
    final value = utf8.decode(bytes.sublist(at, end), allowMalformed: true);
    at = end + 1;
    return value;
  }

  try {
    final name = text().trim(), map = text().trim();
    text(); // Its folder.
    text(); // The name of the game.
    var appid = data.getUint16(at, Endian.little);
    final [players, most, bots, _, _, password, secure] =
        bytes.sublist(at + 2, at + 9);
    at += 9;
    text(); // Its version.
    var game = port;
    if (at < bytes.length) {
      final more = bytes[at++];
      if (more & 0x80 != 0) {
        game = data.getUint16(at, Endian.little);
        at += 2;
      }
      if (more & 0x10 != 0) at += 8;
      if (more & 0x40 != 0) {
        at += 2;
        text();
      }
      if (more & 0x20 != 0) text();
      // The first number is too small for newer games.
      if (more & 0x01 != 0) appid = data.getUint32(at, Endian.little) & 0xffffff;
    }
    return (
      address: '$host:$game',
      queryPort: port,
      ping: ping,
      appid: appid,
      players: players,
      most: most,
      bots: bots,
      password: password == 1,
      secure: secure == 1,
      map: map,
      name: name.isEmpty ? '$host:$game' : name,
    );
  } on RangeError {
    return null;
  }
}

/// Asks the server at [address] itself. Null when it does not answer.
Future<GameServer?> askServer(
  String address, {
  Duration patience = const Duration(seconds: 2),
}) async {
  final colon = address.lastIndexOf(':');
  final host = address.substring(0, colon);
  final port = int.parse(address.substring(colon + 1));
  RawDatagramSocket? socket;
  try {
    final ip = InternetAddress.tryParse(host) ??
        (await InternetAddress.lookup(host, type: InternetAddressType.IPv4))
            .first;
    final open = socket = await RawDatagramSocket.bind(
      ip.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
    final question = [
      ...List.filled(4, 0xff),
      0x54,
      ...ascii.encode('Source Engine Query'),
      0,
    ];
    final clock = Stopwatch()..start();
    open.send(question, ip, port);
    await for (final event in open.timeout(patience)) {
      if (event != RawSocketEvent.read) continue;
      final reply = open.receive();
      if (reply == null || reply.address != ip || reply.port != port) continue;
      final bytes = reply.data;
      if (bytes.length == 9 && bytes[4] == 0x41) {
        // It wants to see that the address is not made up.
        clock.reset();
        open.send([...question, ...bytes.sublist(5)], ip, port);
        continue;
      }
      return parseServerInfo(bytes, host, port, clock.elapsedMilliseconds);
    }
  } on TimeoutException {
    // It is off, or does not want to be asked.
  } on SocketException {
    // No such place, or no connection.
  } finally {
    socket?.close();
  }
  return null;
}

/// Servers the user keeps in Tintcade. Steam has a list of its own, which is
/// only shown.
class ServerFavorites {
  ServerFavorites([File? file])
      : _file = file ?? File('${configDir().path}/servers.json');

  final File _file;

  Future<List<({String address, String name})>> of(int appid) async => [
        for (final item in _asList((await _read())['$appid']) ?? const [])
          if (serverAddress('${_asMap(item)['address']}') case final address?)
            (
              address: address,
              name: _nonEmpty(_asMap(item)['name']) ?? address,
            ),
      ];

  Future<Map<String, dynamic>> _read() async {
    try {
      return _asMap(jsonDecode(await _file.readAsString()));
    } on FileSystemException {
      return {};
    } on FormatException {
      return {};
    }
  }

  Future<void> put(int appid, String address, String name, bool on) =>
      inTurn(_file.path, () async {
        final all = await _read();
        final rest = [
          for (final item in _asList(all['$appid']) ?? const [])
            if (_asMap(item)['address'] != address) item,
        ];
        await replaceFile(
          _file,
          jsonEncode({
            ...all,
            '$appid': [
              ...rest,
              if (on) {'address': address, 'name': name},
            ],
          }),
        );
      });
}
