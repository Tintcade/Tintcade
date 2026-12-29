part of '../steam.dart';

/// The fields of a protobuf message, by number. Steam's services speak it.
typedef ProtoFields = Map<int, List<Object>>;

/// Writes [fields]: an int as a varint, a [SteamId] as fixed64, and text.
Uint8List protoEncode(Map<int, Object> fields) {
  final out = BytesBuilder();
  void varint(int value) {
    var rest = value;
    while (rest > 0x7f || rest < 0) {
      out.addByte(rest & 0x7f | 0x80);
      rest = rest >>> 7;
    }
    out.addByte(rest);
  }

  for (final MapEntry(key: number, :value) in fields.entries) {
    switch (value) {
      case final SteamId id:
        varint(number << 3 | 1);
        out.add(
          (ByteData(8)..setUint64(0, int.parse(id.value), Endian.little))
              .buffer
              .asUint8List(),
        );
      case final String text:
        final bytes = utf8.encode(text);
        varint(number << 3 | 2);
        varint(bytes.length);
        out.add(bytes);
      case final int count:
        varint(number << 3);
        varint(count);
      default:
        throw ArgumentError.value(value);
    }
  }
  return out.takeBytes();
}

class SteamId {
  const SteamId(this.value);

  final String value;
}

/// Reads a message: numbers as int, everything with a length as bytes.
ProtoFields protoDecode(Uint8List bytes) {
  final fields = <int, List<Object>>{};
  final data = ByteData.sublistView(bytes);
  var at = 0;
  int varint() {
    var value = 0;
    for (var shift = 0; shift < 64; shift += 7) {
      final byte = bytes[at++];
      value |= (byte & 0x7f) << shift;
      if (byte < 0x80) return value;
    }
    throw const FormatException('varint');
  }

  while (at < bytes.length) {
    final key = varint();
    final Object value;
    switch (key & 7) {
      case 0:
        value = varint();
      case 1:
        value = data.getUint64(at, Endian.little);
        at += 8;
      case 2:
        final length = varint();
        value = Uint8List.sublistView(bytes, at, at + length);
        at += length;
      case 5:
        value = data.getUint32(at, Endian.little);
        at += 4;
      default:
        throw const FormatException('wire type');
    }
    (fields[key >> 3] ??= []).add(value);
  }
  return fields;
}

extension on ProtoFields {
  int number(int field) => switch (this[field]?.last) {
        final int value => value,
        _ => 0,
      };

  String text(int field) => switch (this[field]?.last) {
        final Uint8List value => utf8.decode(value, allowMalformed: true),
        _ => '',
      };

  Iterable<ProtoFields> messages(int field) =>
      (this[field] ?? const []).whereType<Uint8List>().map(protoDecode);
}

/// Sends a request to one of Steam's services and returns its answer.
typedef SteamServiceCall = Future<ProtoFields> Function(
  String method,
  Map<int, Object> fields,
);

/// Asks Steam's services through the running Steam, as the user it is signed in
/// as. It needs neither a sign-in of its own nor Steam's browser.
class SteamService {
  SteamService._(this._process, this._root) {
    _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_read, onDone: _ended, onError: (_) => _ended());
    unawaited(_process.stderr.drain<void>());
    // Writing to a helper that is gone is noticed by its closed output.
    unawaited(_process.stdin.done.catchError((_) {}));
  }

  /// The helper, where there is no bundle around it.
  static String? executableForTests;

  static Future<SteamService?>? _current;

  final Process _process;
  final String _root;
  final _ready = Completer<bool>();
  final _waiting = <String, Completer<ProtoFields>>{};
  Timer? _idle;
  int _number = 0;

  static Future<SteamService?> _open() async {
    final executable = executableForTests ??
        (Platform.isLinux ? _overlayExecutable() : null);
    final root = await _currentSteamRoot();
    if (executable == null || root == null) return null;
    final current = await _current;
    if (current != null && current._root == root) return current;
    current?._close();
    return _current = _start(executable, root);
  }

  static Future<SteamService?> _start(String executable, String root) async {
    try {
      final service = SteamService._(
        await Process.start(executable, ['--steam-service', root]),
        root,
      );
      if (await service._ready.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => false,
      )) {
        service._rest();
        return service;
      }
      service._close();
    } catch (error) {
      logOverlay('steam service: ${error.runtimeType}');
    }
    _current = null;
    return null;
  }

  /// Whether the running Steam takes calls.
  static Future<bool> available() async => await _open() != null;

  static Future<ProtoFields> call(
    String method,
    Map<int, Object> fields,
  ) async {
    final service = await _open();
    if (service == null) {
      throw PlatformExceptionText('Steam is not running.');
    }
    return service._call(method, fields);
  }

  Future<ProtoFields> _call(String method, Map<int, Object> fields) {
    final number = '${++_number}';
    final answer = _waiting[number] = Completer<ProtoFields>();
    _idle?.cancel();
    _process.stdin.writeln(
      'call $number $method#1 ${base64Encode(protoEncode(fields))}',
    );
    return answer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _waiting.remove(number);
        throw PlatformExceptionText('Steam did not answer.');
      },
    ).whenComplete(_rest);
  }

  void _rest() {
    _idle?.cancel();
    if (_waiting.isEmpty) _idle = Timer(const Duration(seconds: 20), _close);
  }

  void _read(String line) {
    if (line == 'service') {
      if (!_ready.isCompleted) _ready.complete(true);
      return;
    }
    final parts = line.split(' ');
    if (parts.length != 4 || parts[0] != 'answer') return;
    final answer = _waiting.remove(parts[1]);
    if (answer == null) return;
    // EResult
    switch (parts[2]) {
      case '1':
        try {
          answer.complete(protoDecode(base64Decode(parts[3])));
        } catch (_) {
          answer.completeError(
            PlatformExceptionText('Steam sent an unexpected reply.'),
          );
        }
      case '84':
        answer.completeError(
          PlatformExceptionText('Steam wants you to wait a moment.'),
        );
      default:
        logOverlay('steam service: result ${parts[2]}');
        answer.completeError(PlatformExceptionText('Steam did not allow it.'));
    }
  }

  void _close() {
    // It ends when its input does.
    unawaited(_process.stdin.close().catchError((_) {}));
    _ended();
  }

  void _ended() {
    _idle?.cancel();
    if (!_ready.isCompleted) _ready.complete(false);
    final gone = _waiting.values.toList();
    _waiting.clear();
    for (final answer in gone) {
      answer.completeError(PlatformExceptionText('Steam was closed.'));
    }
    unawaited(_forget());
  }

  Future<void> _forget() async {
    final current = _current;
    if (current != null && await current == this && _current == current) {
      _current = null;
    }
  }
}

/// EFriendRelationship
const _friends = 3;

/// Accepts the friend request of [id], or asks them when there is none. True
/// when they are a friend now.
Future<bool> addSteamFriend(
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('Player.AddFriend', {1: SteamId(id)});
  final result = answer.number(3);
  if (result > 1) {
    logOverlay('add friend: result $result');
    throw PlatformExceptionText(switch (result) {
      15 || 40 => 'They cannot be added.',
      25 => 'Your friends list is full.',
      84 => 'Steam wants you to wait before adding more friends.',
      _ => 'Steam did not add them.',
    });
  }
  return answer.number(2) == _friends;
}

/// Turns down the friend request of [id], as Steam's own "Ignore" does.
Future<void> ignoreSteamRequest(
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('Player.RemoveFriend', {1: SteamId(id)});
}

/// The user's conversations, as Steam keeps them.
class ServiceChat implements SteamChat {
  ServiceChat(this._user, {this._call = SteamService.call});

  final String _user;
  final SteamServiceCall _call;

  @override
  Future<bool> get extended => Future.value(true);

  @override
  Future<List<SteamChatLine>> history(String friend, {int count = 50}) async {
    final answer = await _call('FriendMessages.GetRecentMessages', {
      1: SteamId(_user),
      2: SteamId(friend),
      3: count,
      6: 1,
    });
    final account = steamAccountIdFromId64(friend);
    return [
      for (final line in answer.messages(1).toList().reversed)
        if (line.text(3) case final text when text.isNotEmpty)
          (text: text, mine: '${line.number(1)}' != account, time: line.number(2)),
    ];
  }

  @override
  Future<void> send(String friend, String text) async {
    await _call('FriendMessages.SendMessage', {
      1: SteamId(friend),
      2: 1,
      // Steam turns "/sticker" and ":emoticon:" into markup. What the user
      // typed must not become any.
      3: text.replaceAll(r'\', r'\\').replaceAll('[', r'\['),
      4: 1,
      5: 1,
    });
  }

  @override
  Future<List<SteamChatSession>> sessions(int since) async => [
        for (final session in (await _call(
          'FriendMessages.GetActiveMessageSessions',
          {1: since, 2: 1},
        ))
            .messages(1))
          (
            friend: '${_steamId64Base + session.number(1)}',
            last: session.number(2),
            unread: session.number(4) > 0,
          ),
      ];

  @override
  Future<void> read(String friend, int time) async {
    await _call('FriendMessages.AckMessage', {1: SteamId(friend), 2: time});
  }

  @override
  Future<SteamStickers> stickers() async {
    final emoticons = (await _call('Player.GetEmoticonList', const {}))
        .messages(1)
        .toList()
      ..sort((a, b) {
        final used = b.number(3).compareTo(a.number(3));
        return used != 0 ? used : b.number(5).compareTo(a.number(5));
      });
    final stickers = <String>{};
    var start = 0;
    for (var page = 0; page < 5; page++) {
      final items = await _call('Econ.GetInventoryItemsWithDescriptions', {
        1: SteamId(_user),
        2: 753, // Steam's own items.
        3: 6,
        4: 1,
        if (start != 0) 8: start,
        9: 1000,
      });
      for (final item in items.messages(2)) {
        if (item.messages(26).any((tag) => tag.text(3) == 'item_class_11')) {
          stickers.add(item.text(14));
        }
      }
      start = items.number(5);
      if (items.number(4) == 0 || start == 0) break;
    }
    return (
      stickers: stickers.where((name) => name.isNotEmpty).toList(),
      emoticons: [
        for (final emoticon in emoticons)
          if (emoticon.text(1).replaceAll(':', '') case final name
              when name.isNotEmpty)
            name,
      ],
    );
  }
}

/// The balance of the user Steam is signed in as.
Future<SteamWallet> steamServiceWallet({
  SteamServiceCall call = SteamService.call,
}) async {
  final answer =
      await call('UserAccount.GetClientWalletDetails', const {3: 1});
  final balance = answer.text(14);
  if (balance.isEmpty) {
    throw PlatformExceptionText('Steam sent an unexpected wallet reply.');
  }
  return SteamWallet(balance: balance, country: answer.text(3));
}
