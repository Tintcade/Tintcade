import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'notifications.dart';
import 'platform.dart' show errorText;
import 'steam.dart';

/// Steam friends and the chats with them, for the Friends page.
///
/// It asks the running Steam only while Tintcade is used: often while the page
/// is open, and otherwise once a minute for new messages.
class FriendsModel extends ChangeNotifier {
  FriendsModel({
    this._loadPeople = steamPeople,
    this._loadSocial = steamLocalSocial,
    this._loadNames = steamAppNames,
    this._loadAvatars = steamAvatars,
    this._loadAccount = steamAccount,
    this._openChat = runningSteamChat,
  });

  final Future<SteamPeople?> Function() _loadPeople;
  final Future<SteamLocalSocial?> Function() _loadSocial;
  final Future<Map<int, String>> Function(Iterable<int>) _loadNames;
  final Future<Map<String, String>> Function(Iterable<String>) _loadAvatars;
  final Future<SteamAccount?> Function() _loadAccount;
  final Future<SteamChat?> Function(String user) _openChat;

  SteamPeople? _people;
  Map<int, String> _games = const {};
  final _avatars = <String, String>{};
  bool _loaded = false;

  /// Requests that were answered here, until Steam tells the same.
  final _answered = <String>{};

  String _user = '';
  String _chatWith = '';
  final _lines = <String, List<SteamChatLine>>{};
  final _last = <String, int>{};

  /// What [_last] was when the messages were loaded.
  final _loadedAt = <String, int>{};
  final _unread = <String>{};
  final _errors = <String, String>{};
  int? _since;
  SteamStickers? _stickers;
  String _stickersError = '';

  /// What was typed but not sent, for each friend.
  final drafts = <String, String>{};

  bool _connected = false;
  bool _shown = false;
  bool _notify = false;
  bool _busy = false;
  bool _again = false;
  bool _disposed = false;
  DateTime? _peopleAt;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  /// Whether Steam was asked at least once.
  bool get loaded => _loaded;

  /// Null while Steam is closed.
  SteamPeople? get people => _people;

  List<SteamPerson> get requests => [
        for (final person in _people?.requests ?? const <SteamPerson>[])
          if (!_answered.contains(person.id)) person,
      ];

  String get chatWith => _chatWith;
  List<SteamChatLine>? get lines => _lines[_chatWith];
  String get chatError => _errors[_chatWith] ?? '';
  SteamStickers? get stickers => _stickers;
  String get stickersError => _stickersError;
  bool get hasUnread => _unread.isNotEmpty;
  bool isUnread(String id) => _unread.contains(id);

  /// Friends with a conversation, the latest first.
  List<String> get recentChats =>
      _last.keys.toList()..sort((a, b) => _last[b]!.compareTo(_last[a]!));

  String avatar(String id) => _avatars[id] ?? '';

  SteamPerson? find(String id) {
    final people = _people;
    if (people == null) return null;
    for (final person in [
      ...people.friends,
      ...people.requests,
      ...people.recent,
    ]) {
      if (person.id == id) return person;
    }
    return null;
  }

  bool isFriend(String id) =>
      _people?.friends.any((person) => person.id == id) ?? false;

  String status(SteamPerson person) {
    if (person.met > 0) {
      return [
        ?_games[person.app],
        notificationAge(
          DateTime.fromMillisecondsSinceEpoch(person.met * 1000),
          DateTime.now(),
        ),
      ].join(' · ');
    }
    return steamPersonStatus(person, _games);
  }

  /// How to join [person], when their game allows it.
  static SteamInvite? inviteOf(SteamPerson person) {
    final app = person.app ?? 0;
    if (!person.playing ||
        app <= 0 ||
        person.lobby.isEmpty && person.connect.isEmpty) {
      return null;
    }
    return (appid: app, lobby: person.lobby, connect: person.connect);
  }

  /// [connected] is whether the user uses Steam in Tintcade, [notify] whether
  /// to tell about messages because Steam itself does not.
  void watch({
    required bool shown,
    required bool connected,
    bool notify = false,
  }) {
    _notify = notify;
    if (shown == _shown && connected == _connected) return;
    final opened = shown && !_shown;
    _shown = shown;
    _connected = connected;
    _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _schedule());
    if (opened) {
      _peopleAt = null;
      _unread.remove(_chatWith);
      _schedule(now: true);
    } else {
      _schedule();
    }
  }

  void _schedule({bool now = false}) {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_connected) return;
    final state = WidgetsBinding.instance.lifecycleState;
    final used = state == null || state == AppLifecycleState.resumed;
    final Duration wait;
    if (_shown && used) {
      wait = Duration(seconds: _people == null ? 5 : 3);
    } else if (_shown && state == AppLifecycleState.inactive) {
      // It can still be seen next to another window.
      wait = const Duration(seconds: 10);
    } else if (used) {
      wait = const Duration(minutes: 1);
    } else {
      return;
    }
    if (now) {
      unawaited(refresh());
    } else {
      _timer = Timer(wait, () => unawaited(refresh()));
    }
  }

  Future<void> refresh({bool people = false}) async {
    if (people) _peopleAt = null;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    _again = false;
    try {
      final now = DateTime.now();
      final at = _peopleAt;
      if (_shown &&
          (at == null || now.difference(at) > const Duration(seconds: 12))) {
        _peopleAt = now;
        await _refreshPeople();
      }
      if (!_shown || _people != null) await _refreshChats();
    } catch (error) {
      logOverlay('friends page: ${error.runtimeType}');
    } finally {
      _busy = false;
      _schedule(now: _again);
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _refreshPeople() async {
    final people = await _loadPeople();
    if (_disposed) return;
    _loaded = true;
    _people = people;
    if (people == null) {
      _changed();
      return;
    }
    // Steam agrees, or someone asked again.
    _answered.removeWhere(
      (id) => !people.requests.any((person) => person.id == id),
    );
    final games = await _loadNames({
      for (final person in people.friends.followedBy(people.recent))
        ?person.app,
    });
    if (_disposed) return;
    _games = games;
    _changed();
    final everyone = {
      for (final person in [
        ...people.requests,
        ...people.friends,
        ...people.recent,
      ])
        person.id,
    };
    if (_avatars.isEmpty) {
      final social = await _loadSocial();
      for (final friend in social?.friends ?? const <SteamOverlayFriend>[]) {
        if (friend.avatar.isNotEmpty) _avatars[friend.id] = friend.avatar;
      }
    }
    final missing = everyone.where((id) => !_avatars.containsKey(id));
    if (missing.isNotEmpty) _avatars.addAll(await _loadAvatars(missing));
    _changed();
  }

  Future<SteamChat?> _chat() async {
    final account = await _loadAccount();
    if (account == null) return null;
    if (_user != account.id) {
      if (_user.isNotEmpty) _forget();
      _user = account.id;
    }
    return _openChat(account.id);
  }

  /// Someone else is signed in now.
  void _forget() {
    _chatWith = '';
    _lines.clear();
    _last.clear();
    _loadedAt.clear();
    _unread.clear();
    _errors.clear();
    _answered.clear();
    _avatars.clear();
    drafts.clear();
    _since = null;
    _stickers = null;
    _stickersError = '';
    _changed();
  }

  Future<void> _refreshChats() async {
    final chat = await _chat();
    if (chat == null || _disposed) return;
    final since = _since;
    final sessions = await chat.sessions(since ?? 0);
    if (_disposed) return;
    var changed = false;
    for (final session in sessions) {
      if (session.last <= (_last[session.friend] ?? 0)) continue;
      changed = true;
      _last[session.friend] = session.last;
      if (session.last > (_since ?? 0)) _since = session.last;
      if (_shown && session.friend == _chatWith) continue;
      if (!session.unread) continue;
      _unread.add(session.friend);
      if (since != null && _notify && !_shown) {
        unawaited(_tell(chat, session.friend));
      }
    }
    // Nobody wrote yet, which is an answer as well.
    _since ??= 1;
    if (changed) _changed();
    final open = _chatWith;
    if (_shown && open.isNotEmpty) {
      final known = _lines[open];
      if (known == null ||
          _errors.containsKey(open) ||
          (_last[open] ?? 0) > (_loadedAt[open] ?? 0)) {
        await _loadLines(chat, open);
      }
    }
  }

  Future<void> _tell(SteamChat chat, String friend) async {
    try {
      final line = (await chat.history(friend, count: 1)).lastOrNull;
      if (line == null || line.mine || _disposed) return;
      final person = find(friend) ??
          (await _loadPeople())?.friends
              .where((person) => person.id == friend)
              .firstOrNull;
      notifications.notify(
        title: person == null
            ? 'Steam message'
            : person.nickname.isEmpty
                ? person.name
                : person.nickname,
        body: steamChatPreview(line.text),
        icon: 'chat',
      );
    } catch (_) {
      // It still counts as unread.
    }
  }

  Future<void> _loadLines(SteamChat chat, String friend) async {
    final before = _last[friend] ?? 0;
    try {
      final lines = await chat.history(friend);
      if (_disposed) return;
      _loadedAt[friend] = before;
      final failed = _errors.remove(friend) != null;
      if (!failed && listEquals(_lines[friend], lines)) return;
      _lines[friend] = lines;
      final last = lines.lastOrNull;
      if (last != null && last.time > (_last[friend] ?? 0)) {
        _last[friend] = last.time;
      }
      if (_shown && friend == _chatWith) {
        _unread.remove(friend);
        if (last != null && !last.mine) {
          unawaited(chat.read(friend, last.time).catchError((_) {}));
        }
      }
    } catch (error) {
      _errors[friend] = errorText(error);
    }
    _changed();
  }

  /// Opens the conversation with a friend; empty closes it.
  void open(String friend) {
    if (_chatWith == friend) return;
    _chatWith = friend;
    _unread.remove(friend);
    _changed();
    if (friend.isNotEmpty) unawaited(_reload(friend));
  }

  Future<void> _reload(String friend) async {
    try {
      final chat = await _chat();
      if (_disposed) return;
      if (chat != null) {
        await _loadLines(chat, friend);
        return;
      }
      _errors[friend] = 'Steam is closed.';
    } catch (error) {
      _errors[friend] = errorText(error);
    }
    _changed();
  }

  /// False when it was not sent; the text is a draft again then.
  Future<bool> send(String friend, String text) async {
    try {
      final chat = await _chat();
      if (chat == null) throw StateError('closed');
      await chat.send(friend, text);
      await _loadLines(chat, friend);
      return true;
    } catch (error) {
      if (!text.startsWith('/sticker ')) drafts[friend] = text;
      _errors[friend] =
          error is StateError ? 'Steam is closed.' : errorText(error);
      _changed();
      return false;
    }
  }

  Future<void> loadStickers() async {
    if (_stickers != null) return;
    _stickersError = '';
    try {
      _stickers = await (await _chat())?.stickers();
      if (_stickers == null) _stickersError = 'Steam is closed.';
    } catch (error) {
      _stickersError = errorText(error);
    }
    _changed();
  }

  /// Accepts or ignores a request. For anyone else [accept] sends one.
  Future<void> answer(SteamPerson person, {required bool accept}) async {
    if (!_answered.add(person.id)) return;
    _changed();
    try {
      if (accept) {
        final friends = await addSteamFriend(person.id);
        if (!friends) {
          notifications.notify(
            title: person.name,
            body: 'Friend request sent.',
            icon: 'person_add',
          );
        }
      } else {
        await ignoreSteamRequest(person.id);
      }
    } catch (error) {
      _answered.remove(person.id);
      notifications.notify(
        title: accept ? 'Could not add ${person.name}' : 'Could not ignore',
        body: errorText(error),
        icon: 'error',
      );
    }
    _changed();
    // Steam tells about the change a moment later.
    Timer(const Duration(seconds: 1), () {
      if (!_disposed) unawaited(refresh(people: true));
    });
  }

  Future<void> join(SteamInvite invite, String friend) async {
    try {
      await joinSteamInvite(invite, friend);
    } catch (error) {
      notifications.notify(
        title: 'Could not join',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}

/// A message in one line of plain text.
String steamChatPreview(String raw) {
  final content = steamChatContent(raw);
  if (content.sticker.isNotEmpty) return 'Sent a sticker';
  var next = 0;
  return content.text.replaceAllMapped(
    '\uFFFC',
    (_) => ':${content.emoticons[next++]}:',
  );
}
