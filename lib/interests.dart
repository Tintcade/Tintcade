import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'paths.dart';
import 'steam.dart';

/// The games the user follows and those they never want to see in the stores.
/// Steam tells what was chosen there. It lets no program change that, so what
/// is chosen here stays in Tintcade and counts more.
class Interests extends ChangeNotifier {
  Interests({
    this._file = interestsFile,
    this._account = steamAccount,
    this._load = steamInterests,
  });

  final File Function() _file;
  final Future<SteamAccount?> Function() _account;
  final Future<({Set<int> followed, Set<int> ignored})> Function(String user)
      _load;

  Map<int, bool> _follow = {};
  Map<int, bool> _ignore = {};
  Set<int> _followed = const {};
  Set<int> _ignored = const {};
  Future<void>? _own;
  Future<void>? _steam;

  bool follows(int? appid) => _follow[appid] ?? _followed.contains(appid);
  bool ignores(int? appid) => _ignore[appid] ?? _ignored.contains(appid);

  Iterable<int> get followed =>
      {..._followed, ..._follow.keys}.where(follows);

  static Map<int, bool> _read(Object? raw) => {
        if (raw is Map)
          for (final MapEntry(:key, :value) in raw.entries)
            if (int.tryParse('$key') case final id? when value is bool)
              id: value,
      };

  Future<void> load() async {
    await (_own ??= _readOwn());
    await (_steam ??= _readSteam());
  }

  Future<void> _readOwn() async {
    try {
      final raw = jsonDecode(await _file().readAsString());
      if (raw is! Map) return;
      _follow = {..._read(raw['follow']), ..._follow};
      _ignore = {..._read(raw['ignore']), ..._ignore};
      notifyListeners();
    } on IOException {
      // Nothing was chosen yet.
    } on FormatException {
      // It is written anew.
    }
  }

  Future<void> _readSteam() async {
    try {
      final user = (await _account())?.id;
      if (user == null) return;
      final known = await _load(user);
      _followed = known.followed;
      _ignored = known.ignored;
      notifyListeners();
    } catch (_) {
      // Steam is closed. It is asked again the next time.
      _steam = null;
    }
  }

  Future<void> follow(int appid, bool on) {
    _follow[appid] = on;
    return _save();
  }

  Future<void> ignore(int appid, bool on) {
    _ignore[appid] = on;
    return _save();
  }

  Future<void> _save() async {
    notifyListeners();
    // What was chosen before must not be lost.
    await (_own ??= _readOwn());
    Map<String, bool> plain(Map<int, bool> of) =>
        {for (final MapEntry(:key, :value) in of.entries) '$key': value};
    final file = _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({'follow': plain(_follow), 'ignore': plain(_ignore)}),
    );
  }
}

final interests = Interests();

/// The games nobody else sees the user has or plays.
class PrivateGames {
  PrivateGames({this._load = steamPrivateGames, this._set = setSteamPrivate});

  final Future<Set<int>> Function() _load;
  final Future<void> Function(Iterable<int> appids, bool private) _set;

  /// Null while Steam did not say yet.
  Set<int>? _games;

  /// Null when it is not known.
  bool? has(int? appid) => appid == null ? null : _games?.contains(appid);

  Future<void> load() async {
    try {
      _games ??= await _load();
    } catch (_) {
      // Steam is closed.
    }
  }

  Future<void> set(int appid, bool private) async {
    await _set([appid], private);
    final games = _games ??= {};
    private ? games.add(appid) : games.remove(appid);
  }
}

final privateGames = PrivateGames();
