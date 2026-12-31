part of '../steam.dart';

typedef SteamChatLine = ({String text, bool mine, int time});

/// Oldest first, unlike what Aurelia prints.
List<SteamChatLine> parseSteamChat(String output) => [
      for (final raw in _asList(jsonDecode(output))?.reversed ?? const [])
        if (_asMap(raw) case final line when '${line['message'] ?? ''}' != '')
          (
            text: '${line['message']}',
            mine: line['from_self'] == true,
            time: _asInt(line['timestamp']) ?? 0,
          ),
    ];

/// A message as it is shown. Every U+FFFC in [text] stands for one of the
/// [emoticons].
typedef SteamChatContent = ({
  String text,
  String sticker,
  List<String> emoticons,
});

final _chatSticker = RegExp(r'\[sticker type="([^"]+)"[^\]]*\](\[/sticker\])?');
final _chatTag = RegExp(
  r'(?<!\\)\[/?(b|i|u|h[1-5]|code|pre|quote|spoiler|strike|noparse|url|img|og|'
  r'random|flip|roomeffect|tradeoffer|broadcastinvite|broadcastviewrequest|'
  r'gameinvite|lobbyinvite|invite)\b[^\]]*\]',
);

/// Reads the markup Steam's chat uses.
SteamChatContent steamChatContent(String raw) {
  final sticker = _chatSticker.firstMatch(raw);
  if (sticker != null && raw.trim() == sticker[0]) {
    return (text: '', sticker: sticker[1]!, emoticons: const []);
  }
  final emoticons = <String>[];
  final text = raw
      .replaceAll('\uFFFC', '')
      .replaceAllMapped(_chatSticker, (match) => match[1]!)
      .replaceAllMapped(
        RegExp(r'\[emoticon\]([^\[\]]+)\[/emoticon\]'),
        (match) {
          emoticons.add(match[1]!);
          return '\uFFFC';
        },
      )
      // How the running Steam writes them.
      .replaceAllMapped(RegExp('\u02D0([A-Za-z0-9_]+)\u02D0'), (match) {
        emoticons.add(match[1]!);
        return '\uFFFC';
      })
      .replaceAll(
        RegExp(r'\[(lobbyinvite|gameinvite|invite)\b[^\]]*\]'),
        'Game invite',
      )
      .replaceAllMapped(
        RegExp(r'\[(?:url|og)\b[^\]]*?="?([^"\s\]]+)[^\]]*\](.*?)\[/(?:url|og)\]',
            dotAll: true),
        (match) {
          final label = match[2]!.replaceAll(_chatTag, '').trim();
          return label.isEmpty || label == match[1]
              ? match[1]!
              : '$label (${match[1]})';
        },
      )
      .replaceAllMapped(
        RegExp(r'\[img\b[^\]]*?src="?([^"\s\]]+)[^\]]*\]'),
        (match) => match[1]!,
      )
      .replaceAll(_chatTag, '')
      .replaceAllMapped(RegExp(r'\\([\[\]\\])'), (match) => match[1]!);
  return (text: text.trim(), sticker: '', emoticons: emoticons);
}

final _chatPicture = RegExp(
  r'https://[^\s<>"]+\.(?:png|jpe?g|gif|webp)(?:\?[^\s<>"]*)?|'
  r'https://images\.steamusercontent\.com/ugc/[^\s<>"]+',
  caseSensitive: false,
);

/// The pictures a message has. Only from where Steam keeps the ones people
/// send, and the two services its own chat has: any other site would learn who
/// opened the chat, and when.
List<String> steamChatPictures(String text) => [
      for (final match in _chatPicture.allMatches(text))
        if (Uri.tryParse(match[0]!) case final uri?)
          if (const [
            'steamusercontent.com',
            'steamstatic.com',
            'steamuserimages-a.akamaihd.net',
            'giphy.com',
            'tenor.com',
          ].any((host) => uri.host == host || uri.host.endsWith('.$host')))
            match[0]!,
    ];

/// What a friend invites to: a lobby, whatever [connect] means to the game, or
/// a game that runs on their computer.
typedef SteamInvite = ({
  int appid,
  String lobby,
  String connect,
  String remotePlay,
});

final _chatInvite = RegExp(
  r'^\s*\[(lobbyinvite|gameinvite)\b((?:"(?:\\.|[^"\\])*"|[^"\]])*)\]',
);

SteamInvite? steamInvite(String raw) {
  final match = _chatInvite.firstMatch(raw);
  if (match == null) return null;
  String value(String name) =>
      RegExp('(?:^|\\s)$name="((?:\\\\.|[^"\\\\])*)"')
          .firstMatch(match[2]!)?[1]
          ?.replaceAllMapped(RegExp(r'\\(.)'), (escaped) => escaped[1]!) ??
      '';
  final appid = int.tryParse(value('appid')) ?? 0;
  final lobby = match[1] == 'lobbyinvite' ? value('lobbyid') : '';
  final connect = match[1] == 'gameinvite' ? value('connect') : '';
  final remotePlay = match[1] == 'gameinvite' ? value('remoteplay') : '';
  if (appid <= 0 || lobby.isEmpty && connect.isEmpty && remotePlay.isEmpty) {
    return null;
  }
  // It becomes the end of an address.
  if (!RegExp(r'^[\w=&.:,;%+/|~-]*$').hasMatch(remotePlay)) return null;
  if (lobby.isNotEmpty && !RegExp(r'^[1-9]\d{0,19}$').hasMatch(lobby)) {
    return null;
  }
  return (
    appid: appid,
    lobby: lobby,
    connect: connect,
    remotePlay: remotePlay,
  );
}

/// The address Steam itself opens for an invite from [friend].
String steamInviteUrl(SteamInvite invite, String friend) =>
    invite.lobby.isNotEmpty
        ? 'steam://joinlobby/${invite.appid}/${invite.lobby}/$friend'
        : invite.remotePlay.isNotEmpty
            ? 'steam://remoteplay/connect/$friend'
                '?appid=${invite.appid}&${invite.remotePlay}'
            : 'steam://rungame/${invite.appid}/$friend/'
                '${Uri.encodeComponent(invite.connect)}';

/// How long an invite is offered. Its lobby is most likely gone after.
const steamInviteLife = Duration(hours: 2);

bool steamInviteOpen(SteamChatLine line) =>
    !line.mine &&
    DateTime.now().millisecondsSinceEpoch ~/ 1000 - line.time <
        steamInviteLife.inSeconds &&
    steamInvite(line.text) != null;

typedef SteamStickers = ({List<String> stickers, List<String> emoticons});

/// When each friend's last message was sent, for those not read elsewhere.
typedef SteamChatSession = ({String friend, int last, bool unread});

/// Direct messages without Steam's own chat window.
abstract interface class SteamChat {
  /// Whether it knows stickers and which friends wrote.
  Future<bool> get extended;

  /// Oldest first.
  Future<List<SteamChatLine>> history(String friend, {int count = 50});

  Future<void> send(String friend, String text);

  /// Conversations with messages after [since], in Unix time.
  Future<List<SteamChatSession>> sessions(int since);

  /// Tells Steam that messages up to [time] were seen.
  Future<void> read(String friend, int time);

  /// What the account owns, most recently used first.
  Future<SteamStickers> stickers();
}

/// A chat through Aurelia, which needs a session of its own.
///
/// Steam only delivers new messages to the client that is signed in to its
/// chat, and that stays the user's Steam. So they are asked for instead.
class AureliaChat implements SteamChat {
  AureliaChat(AureliaCommand aurelia)
      : _binary = aurelia.binary,
        _environment = {
          for (final entry in aurelia.environment.entries)
            // Its background process stays signed in between the questions, and
            // leaves by itself soon after the last one.
            if (entry.key != 'AURELIA_NO_DAEMON') entry.key: entry.value,
          'AURELIA_DAEMON_IDLE_TIMEOUT': '2',
        };

  final String _binary;
  final Map<String, String> _environment;

  /// Whether this Aurelia knows stickers and which friends wrote.
  @override
  late final Future<bool> extended = _run(['--help']).then(
    (help) => RegExp(r'^\s+stickers\b', multiLine: true).hasMatch(help),
    onError: (_) => false,
  );

  Future<String> _run(List<String> args) async {
    final result = await runFor(
      const Duration(seconds: 40),
      _binary,
      ['chat', ...args],
      environment: _environment,
    );
    if (result.exitCode == 0) return '${result.stdout}';
    throw PlatformExceptionText(
      aureliaErrorText('${result.stderr}') ??
          aureliaErrorText('${result.stdout}') ??
          'Could not reach Steam.',
    );
  }

  @override
  Future<List<SteamChatLine>> history(String friend, {int count = 50}) async =>
      parseSteamChat(await _run([
        'history',
        '--json',
        if (await extended) '--bbcode',
        '-n',
        '$count',
        friend,
      ]));

  @override
  Future<void> send(String friend, String text) =>
      _run(['send', '--json', friend, '--', text]);

  /// Conversations with messages after [since], in Unix time.
  @override
  Future<List<SteamChatSession>> sessions(int since) async => [
        for (final raw
            in _asList(jsonDecode(
                  await _run(['sessions', '--json', '--since', '$since']),
                )) ??
                const [])
          if (_asMap(raw) case final session)
            (
              friend: '${session['steamid']}',
              last: _asInt(session['last_message']) ?? 0,
              unread: (_asInt(session['unread']) ?? 0) > 0,
            ),
      ];

  @override
  Future<void> read(String friend, int time) async {}

  /// What the account owns, most recently used first.
  @override
  Future<SteamStickers> stickers() async {
    final raw = _asMap(jsonDecode(await _run(['stickers', '--json'])));
    List<String> names(String key) =>
        [for (final name in _asList(raw[key]) ?? const []) '$name'];
    return (stickers: names('stickers'), emoticons: names('emoticons'));
  }
}

/// Direct messages through the Steam that is already running and signed in.
///
/// It passes received messages on only while [reading], and never stickers or
/// older messages. What was sent and received is kept until Tintcade closes.
class LiveSteamChat {
  LiveSteamChat(this._account, this._pass);

  static final _seen = <String, List<SteamChatLine>>{};

  final String _account;
  final void Function(String number, String friend, String text) _pass;
  final _waiting = <String, Completer<bool>>{};
  int _number = 0;
  bool _ready = false;

  /// Whether Steam passes received messages on.
  bool reading = false;

  /// Whether friends can be invited to the game being played.
  bool inviting = false;

  bool get ready => _ready;

  set ready(bool value) {
    _ready = value;
    if (value) return;
    reading = inviting = false;
    for (final sent in _waiting.values) {
      sent.complete(false);
    }
    _waiting.clear();
  }

  List<SteamChatLine> history(String friend) =>
      List.of(_seen['$_account/$friend'] ?? const []);

  void received(String friend, String text) => _add(friend, text, mine: false);

  void _add(String friend, String text, {bool mine = true}) {
    final lines = _seen['$_account/$friend'] ??= [];
    lines.add((
      text: text,
      mine: mine,
      time: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    ));
    if (lines.length > 50) lines.removeAt(0);
  }

  /// Steam's answer to [send].
  void answered(String number, {required bool sent}) =>
      _waiting.remove(number)?.complete(sent);

  Future<void> send(String friend, String text) async {
    if (!await _ask(friend, text)) {
      throw PlatformExceptionText('Steam did not send the message.');
    }
    _add(friend, text);
  }

  /// Invites to the game being played. False when it has no lobby open and
  /// does not say how else to join.
  Future<bool> invite(String friend) => _ask(friend, '');

  Future<bool> _ask(String friend, String text) {
    final number = '${++_number}';
    final answer = _waiting[number] = Completer<bool>();
    _pass(number, friend, text);
    return answer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _waiting.remove(number);
        throw PlatformExceptionText(
          'Steam did not answer. It may not have been sent.',
        );
      },
    );
  }
}
