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
    this._loadNotices = steamNotices,
    this._changeState = pickSteamState,
    this._signIn = signInToSteamFriends,
    this.groupChats = const SteamGroups(),
    this._loadProfiles = steamPublicProfiles,
    this._upload = uploadSteamPicture,
    this._lists = const SteamFriendLists(),
    this._playTogether = inviteToPlayTogether,
  });

  final SteamFriendLists _lists;
  final Future<void> Function(int appid, String friend) _playTogether;

  final Future<String> Function(Uint8List bytes) _upload;

  final Future<Map<String, ({String name, String avatar})>> Function(
    Iterable<String> ids,
  ) _loadProfiles;

  final SteamGroups groupChats;

  final Future<SteamPeople?> Function() _loadPeople;
  final Future<SteamLocalSocial?> Function() _loadSocial;
  final Future<Map<int, String>> Function(Iterable<int>) _loadNames;
  final Future<Map<String, String>> Function(Iterable<String>) _loadAvatars;
  final Future<SteamAccount?> Function() _loadAccount;
  final Future<SteamChat?> Function(String user) _openChat;
  final Future<List<SteamNotice>> Function() _loadNotices;
  final Future<int> Function(int state) _changeState;
  final Future<int?> Function(int? me) _signIn;

  SteamPeople? _people;
  Map<int, String> _games = const {};
  final _avatars = <String, String>{};
  bool _loaded = false;

  /// Requests that were answered here, until Steam tells the same.
  final _answered = <String>{};

  String _user = '';
  bool _talked = false;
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

  /// Whether a few of them are shown elsewhere, where a minute's delay is fine.
  bool _glimpsed = false;
  int _tries = 0;
  bool _notify = false;
  bool _busy = false;
  bool _again = false;
  bool _disposed = false;
  DateTime? _peopleAt;
  DateTime? _tradesAt;
  int? _trades;

  /// What Steam had to say that was shown already.
  final _told = <String>{};
  Timer? _timer;

  /// The Steam that shows the user to friends already.
  int? _signedInWith;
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

  /// The conversations that were opened, in that order.
  final tabs = <String>[];
  static const _mostTabs = 8;

  void closeTab(String id) {
    final at = tabs.indexOf(id);
    if (at >= 0) tabs.removeAt(at);
    if (_chatWith != id) return _changed();
    open(tabs.isEmpty ? '' : tabs[at.clamp(0, tabs.length - 1)]);
  }

  List<SteamChatLine>? get lines => _lines[_chatWith];
  String get chatError => _errors[_chatWith] ?? '';
  SteamStickers? get stickers => _stickers;
  String get stickersError => _stickersError;
  /// Trade offers the user has not looked at.
  int get trades => _trades ?? 0;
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

  /// What to call someone, as far as it is known.
  String nameOf(String id) {
    if (id == _user) return 'You';
    final person = find(id);
    if (person == null) return _names[id] ?? 'Someone';
    return person.nickname.isEmpty ? person.name : person.nickname;
  }

  /// Finds out what [ids] are called and look like, unless it is known.
  Future<void> meet(Iterable<String> ids) async {
    final missing = {
      for (final id in ids)
        if (!_avatars.containsKey(id) ||
            find(id) == null && !_names.containsKey(id))
          id,
    };
    if (missing.isEmpty) return;
    try {
      final profiles = await _loadProfiles(missing);
      if (_disposed) return;
      profiles.forEach((id, profile) {
        if (profile.avatar.isNotEmpty) _avatars[id] = profile.avatar;
        if (profile.name.isNotEmpty) _names[id] = profile.name;
      });
      _changed();
    } catch (_) {
      // Nobody is less of a friend without a picture.
    }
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
    return (
      appid: app,
      lobby: person.lobby,
      connect: person.connect,
      remotePlay: '',
    );
  }

  /// [connected] is whether the user uses Steam in Tintcade, [notify] whether
  /// to tell about messages because Steam itself does not.
  void watch({
    required bool shown,
    required bool connected,
    bool notify = false,
    bool friendNotices = false,
    bool glimpsed = false,
  }) {
    _notify = notify;
    _friendNotices = friendNotices && notify;
    if (!_friendNotices) _around = null;
    if (shown == _shown &&
        connected == _connected &&
        glimpsed == _glimpsed) {
      return;
    }
    final opened = shown && !_shown || glimpsed && !_glimpsed && _people == null;
    _shown = shown;
    _glimpsed = glimpsed;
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
    if (used && _glimpsed && !_shown && _people == null && _tries < 6) {
      // Steam may still be starting.
      _tries++;
      wait = const Duration(seconds: 5);
    } else if (_shown && used) {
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
      final due = at == null ||
          now.difference(at) >
              Duration(seconds: _people == null ? 4 : _shown ? 12 : 50);
      final read = (_shown || _glimpsed) && due;
      if (read) {
        _peopleAt = now;
        await _refreshPeople();
      }
      if (!_shown || _people != null) await _refreshChats();
      if (_shown) {
        await _refreshGroups(now);
        // Nothing else waits for them.
        unawaited(_refreshLists(now));
      } else {
        await _signInOnce();
        if (_friendNotices && !read) {
          if (await _loadPeople() case final people? when !_disposed) {
            await _tellAround(people);
          }
        }
      }
      await _refreshTrades(now);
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
    final loaded = await _loadPeople();
    final people = loaded == null || loaded.me != 0
        ? loaded
        : _withState(loaded, await _signIn(loaded.me));
    if (_disposed) return;
    _loaded = true;
    _people = people;
    if (people != null) await _tellAround(people);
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

  /// Steam signs in again whenever it starts.
  Future<void> _signInOnce() async {
    final steam = steamProcessId();
    if (steam == null || steam == _signedInWith) return;
    final people = await _loadPeople();
    if (people == null || _disposed) return;
    final me = await _signIn(people.me);
    if (me != 0 || await steamStateWanted() == 0) _signedInWith = steam;
  }

  Future<SteamChat?> _chat() async {
    final account = await _loadAccount();
    if (account == null) return null;
    know(account.id);
    _talked = true;
    return _openChat(account.id);
  }

  /// Steam is signed in to [user].
  void know(String user) {
    if (_user == user || _disposed) return;
    if (_user.isNotEmpty) _forget();
    _user = user;
    _changed();
  }

  List<SteamGroup> _groups = const [];
  DateTime? _groupsAt;
  final _authors = <String, List<String>>{};
  final _names = <String, String>{};

  List<SteamGroup> get groups => _groups;

  /// Who wrote each of [lines], in a group only.
  List<String>? get authors => _authors[_chatWith];

  (SteamGroup, SteamRoom)? findRoom(String key) {
    for (final group in _groups) {
      for (final room in group.rooms) {
        if (SteamGroups.key(room) == key) return (group, room);
      }
    }
    return null;
  }

  /// Who is online, by Steam id, with the game they play. Null until known.
  Map<String, int?>? _around;

  /// Whether to tell when friends come online, and who last did.
  bool _friendNotices = false;

  /// Tells who came online or began to play since the last time.
  Future<void> _tellAround(SteamPeople people) async {
    final before = _around;
    final now = {
      for (final person in people.friends)
        if (person.playing || person.status != 'Offline')
          person.id: person.playing ? person.app : null,
    };
    _around = now;
    // Everyone would be new when the user themselves was offline.
    if (before == null || before.isEmpty || !_friendNotices || _shown) return;
    if (people.me == 2) return;
    final names = {for (final person in people.friends) person.id: person};
    final came = [
      for (final id in now.keys)
        if (!before.containsKey(id)) names[id]!,
    ];
    final began = [
      for (final MapEntry(key: id, value: app) in now.entries)
        if (app != null && before.containsKey(id) && before[id] != app)
          names[id]!,
    ];
    String list(List<SteamPerson> people) {
      final shown = [
        for (final person in people.take(3))
          person.nickname.isEmpty ? person.name : person.nickname,
      ].join(', ');
      return people.length > 3 ? '$shown and ${people.length - 3} more' : shown;
    }

    if (came.isNotEmpty) {
      notifications.notify(
        title: 'Friends online',
        body: '${list(came)} came online.',
        icon: 'group',
        target: (page: 'Friends', id: ''),
      );
    }
    if (began.isEmpty) return;
    final games = await _loadNames({for (final person in began) ?person.app});
    if (_disposed) return;
    for (final app in {for (final person in began) person.app}) {
      final players =
          began.where((person) => person.app == app).toList();
      notifications.notify(
        title: list(players),
        body: 'Playing ${games[app] ?? 'a game'}.',
        icon: 'sports_esports',
        target: (page: 'Friends', id: ''),
      );
    }
  }

  Future<void> _refreshGroups(DateTime now) async {
    final at = _groupsAt;
    if (_people == null ||
        at != null && now.difference(at) < const Duration(seconds: 15)) {
      return;
    }
    _groupsAt = now;
    final List<SteamGroup> groups;
    try {
      final social = await _loadSocial();
      groups = await groupChats.list({
        for (final group in social?.groups ?? const <SteamOverlayFriend>[])
          group.id: group.name,
      });
    } catch (_) {
      return;
    }
    if (_disposed) return;
    _groups = groups;
    for (final group in groups) {
      for (final room in group.rooms) {
        final key = SteamGroups.key(room);
        if (room.last > (_last[key] ?? 0)) _last[key] = room.last;
        if (key == _chatWith) continue;
        room.unread ? _unread.add(key) : _unread.remove(key);
      }
    }
    _changed();
  }

  Set<String> _favorites = const {};
  List<SteamFriendGroup> _categories = const [];
  DateTime? _listsAt;

  /// The categories of Steam's friends list.
  List<SteamFriendGroup> get categories => _categories;
  bool isFavorite(String id) => _favorites.contains(id);

  /// They only change when the user does it in Steam itself.
  Future<void> _refreshLists(DateTime now) async {
    final at = _listsAt;
    if (_people == null ||
        at != null && now.difference(at) < const Duration(minutes: 1)) {
      return;
    }
    _listsAt = now;
    try {
      final (favorites, categories) =
          await (_lists.favorites(), _lists.groups()).wait;
      // Something was changed here meanwhile.
      if (_disposed || _listsAt != now) return;
      _favorites = favorites;
      _categories = categories;
      _changed();
    } catch (_) {
      // The friends are there without them.
    }
  }

  Future<void> setFavorite(SteamPerson person, bool on) => _act(
        'Could not change your favourites',
        () async {
          await _lists.setFavorite(person.id, on);
          _listsAt = null;
          _favorites = {
            for (final id in _favorites)
              if (id != person.id) id,
            if (on) person.id,
          };
        },
      );

  Future<void> createCategory(String name, SteamPerson person) => _act(
        'Could not make $name',
        () async {
          await _lists.create(name, member: person.id);
          _listsAt = null;
        },
      );

  Future<void> renameCategory(SteamFriendGroup group, String name) => _act(
        'Could not rename ${group.name}',
        () async {
          await _lists.rename(group, name);
          _putCategory(group, (id: group.id, name: name, members: group.members));
        },
      );

  Future<void> deleteCategory(SteamFriendGroup group) => _act(
        'Could not delete ${group.name}',
        () async {
          await _lists.delete(group);
          _putCategory(group, null);
        },
      );

  Future<void> setCategory(SteamFriendGroup group, SteamPerson person, bool on) =>
      _act(
        'Could not change ${group.name}',
        () async {
          await _lists.put(group, person.id, on);
          _putCategory(group, (
            id: group.id,
            name: group.name,
            members: {
              for (final id in group.members)
                if (id != person.id) id,
              if (on) person.id,
            },
          ));
        },
      );

  void _putCategory(SteamFriendGroup group, SteamFriendGroup? changed) {
    _listsAt = null;
    _categories = [
      for (final other in _categories)
        if (other.id != group.id) other else ?changed,
    ];
  }

  /// Lets [person] play along in the game that runs here.
  Future<void> playTogether(int appid, SteamPerson person) => _act(
        'Could not invite ${person.name}',
        () => _playTogether(appid, person.id),
      );

  Future<void> createGroup(String name, Iterable<String> friends) => _act(
        'Could not make $name',
        () async {
          final key = await groupChats.create(name, friends);
          _groupsAt = null;
          open(key);
        },
      );

  Future<void> inviteToGroup(SteamGroup group, Iterable<String> friends) =>
      _act(
        'Could not invite everyone to ${group.name}',
        () async {
          for (final friend in friends) {
            await groupChats.invite(group.id, friend);
          }
        },
      );

  /// Steam's own list tells what became of it.
  Future<void> _changeGroup(String failure, Future<void> Function() change) =>
      _act(failure, () async {
        await change();
        _groupsAt = null;
      });

  Future<void> renameGroup(SteamGroup group, String name) => _changeGroup(
        'Could not rename ${group.name}',
        () => groupChats.rename(group.id, name),
      );

  Future<void> addRoom(SteamGroup group, String name) => _changeGroup(
        'Could not make $name',
        () => groupChats.addRoom(group.id, name),
      );

  Future<void> renameRoom(SteamRoom room, String name) => _changeGroup(
        'Could not rename ${room.name}',
        () => groupChats.renameRoom(room, name),
      );

  Future<void> deleteRoom(SteamRoom room) => _changeGroup(
        'Could not delete ${room.name}',
        () => groupChats.deleteRoom(room),
      );

  Future<void> _loadRoom(String key) async {
    try {
      final account = await _loadAccount();
      if (account == null) throw StateError('closed');
      final messages = await groupChats.history(key, account.id);
      if (_disposed) return;
      final failed = _errors.remove(key) != null;
      final lines = [for (final message in messages) message.line];
      if (!failed && listEquals(_lines[key], lines)) return;
      _lines[key] = lines;
      final authors = [for (final message in messages) message.from];
      _authors[key] = authors;
      if (_shown && key == _chatWith) {
        _unread.remove(key);
        if (lines.lastOrNull case final last?) {
          unawaited(groupChats.read(key, last.time).catchError((_) {}));
        }
      }
      _changed();
      final unknown = {
        for (final id in authors)
          if (find(id) == null && !_names.containsKey(id)) id,
      };
      if (unknown.isEmpty) return;
      // Asked once: someone without a public name stays "Someone".
      for (final id in unknown) {
        _names[id] = 'Someone';
      }
      for (final MapEntry(key: id, value: profile)
          in (await _loadProfiles(unknown)).entries) {
        if (profile.name.isNotEmpty) _names[id] = profile.name;
        if (profile.avatar.isNotEmpty) _avatars[id] = profile.avatar;
      }
    } catch (error) {
      _errors[key] = error is StateError ? 'Steam is closed.' : errorText(error);
    }
    _changed();
  }

  Future<void> leaveGroup(SteamGroup group) => _act(
        'Could not leave ${group.name}',
        () async {
          await groupChats.leave(group.id);
          _groups = [
            for (final other in _groups)
              if (other.id != group.id) other,
          ];
          if (findRoom(_chatWith) == null && SteamGroups.isRoom(_chatWith)) {
            _chatWith = '';
          }
        },
      );

  Future<void> _act(String failure, Future<void> Function() act) async {
    try {
      await act();
      _changed();
      // Steam tells about the change a moment later.
      Timer(const Duration(seconds: 1), () {
        if (!_disposed) unawaited(refresh(people: true));
      });
    } catch (error) {
      notifications.notify(
        title: failure,
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  Future<void> remove(SteamPerson person) => _act(
        'Could not remove ${person.name}',
        () async {
          await removeSteamFriend(person.id);
          if (_chatWith == person.id) _chatWith = '';
        },
      );

  Future<void> block(SteamPerson person, {bool on = true}) => _act(
        'Could not ${on ? 'block' : 'unblock'} ${person.name}',
        () async {
          await blockSteamPerson(person.id, on: on);
          if (on && _chatWith == person.id) _chatWith = '';
        },
      );

  Future<void> rename(SteamPerson person, String nickname) => _act(
        'Could not rename ${person.name}',
        () => steamApps.setNickname(person.id, nickname),
      );

  bool isBlocked(String id) =>
      _people?.blocked.any((person) => person.id == id) ?? false;

  /// Someone else is signed in now.
  void _forget() {
    _chatWith = '';
    tabs.clear();
    _lines.clear();
    _last.clear();
    _loadedAt.clear();
    _unread.clear();
    _errors.clear();
    _answered.clear();
    _avatars.clear();
    drafts.clear();
    _since = null;
    _groups = const [];
    _groupsAt = null;
    _favorites = const {};
    _categories = const [];
    _listsAt = null;
    _authors.clear();
    _names.clear();
    _around = null;
    _trades = _tradesAt = null;
    _told.clear();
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
    if (_shown && SteamGroups.isRoom(open)) {
      await _loadRoom(open);
    } else if (_shown && open.isNotEmpty) {
      final known = _lines[open];
      if (known == null ||
          _errors.containsKey(open) ||
          (_last[open] ?? 0) > (_loadedAt[open] ?? 0)) {
        await _loadLines(chat, open);
      }
    }
  }

  /// Trade offers have a place of their own.
  void _tellNotices(List<SteamNotice> notices) {
    // The latest goes on top.
    for (final notice in notices.take(8).toList().reversed) {
      if (notice.type == steamTradeNotice || !_told.add(notice.id)) continue;
      if (!_notify) continue;
      notifications.notify(
        title: notice.title,
        body: notice.body,
        icon: notice.icon,
        target: notice.type == 6 || notice.type == 8
            ? (page: 'Stores', id: '')
            : null,
      );
    }
  }

  /// Steam is asked once in a while: offers do not go away in minutes.
  Future<void> _refreshTrades(DateTime now) async {
    final at = _tradesAt;
    // Nobody talked to Steam yet, so it may be closed.
    if (!_talked ||
        at != null && now.difference(at) < const Duration(minutes: 5)) {
      return;
    }
    _tradesAt = now;
    final List<SteamNotice> notices;
    try {
      notices = await _loadNotices();
    } catch (_) {
      return;
    }
    if (_disposed) return;
    _tellNotices(notices);
    final trades =
        notices.where((notice) => notice.type == steamTradeNotice).length;
    final before = _trades;
    if (_disposed || trades == before) return;
    _trades = trades;
    _changed();
    if (before != null && trades > before && _notify) {
      notifications.notify(
        title: 'Steam',
        body: 'You have a new trade offer.',
        icon: 'swap_horiz',
      );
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
        target: (page: 'Friends', id: friend),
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
    if (friend.isNotEmpty && !tabs.contains(friend)) {
      tabs.add(friend);
      if (tabs.length > _mostTabs) tabs.removeAt(0);
    }
    _changed();
    if (friend.isNotEmpty) unawaited(_reload(friend));
  }

  Future<void> _reload(String friend) async {
    if (SteamGroups.isRoom(friend)) return _loadRoom(friend);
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
      if (SteamGroups.isRoom(friend)) {
        await groupChats.send(friend, text);
        await _loadRoom(friend);
        return true;
      }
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

  /// Gives the picture to Steam and sends its address, which Steam's chat shows
  /// as the picture.
  Future<bool> sendPicture(String friend, Uint8List bytes) async {
    final String url;
    try {
      url = await _upload(bytes);
    } catch (error) {
      _errors[friend] = errorText(error);
      _changed();
      return false;
    }
    return send(friend, url);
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

  /// The user's own Steam id, empty until it is known.
  String get user => _user;

  /// How friends see the user, null when Steam did not tell.
  int? get ownState => _people?.me;

  Future<void> setOwnState(int state) async {
    try {
      final now = await _changeState(state);
      if (_people case final people?) _people = _withState(people, now);
      _changed();
    } catch (error) {
      notifications.notify(
        title: 'Could not change your status',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  static SteamPeople _withState(SteamPeople people, int? me) => (
        me: me,
        friends: people.friends,
        requests: people.requests,
        sent: people.sent,
        blocked: people.blocked,
        recent: people.recent,
      );

  /// Invites a friend to the game that runs now.
  Future<void> invite(SteamPerson person) async => notifications.notify(
        title: person.nickname.isEmpty ? person.name : person.nickname,
        body: await SteamOverlaySession.inviteToGame(person.id),
        icon: 'sports_esports',
      );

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
