import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'game_library.dart';
import 'library_filter.dart';
import 'paths.dart';
import 'platform.dart' show PlatformExceptionText;
import 'steam.dart';

/// Which games are hidden, and the collections they are in: the ones made here,
/// and those of Steam's library. Steam games go into Steam's when it is open.
class Shelves extends ChangeNotifier {
  Shelves({
    this._steam = steamCollections,
    this._store = const SteamCollectionStore(),
    this._read = steamFacts,
    this._extras = const SteamExtras(),
  });

  final SteamExtras _extras;

  final Future<Map<int, SteamFacts>> Function(Set<int> appids) _read;

  final SteamCollectionStore _store;

  /// Whether the user uses Steam in Tintcade.
  bool _useSteam = false;

  final Future<SteamCollections> Function() _steam;

  final _own = <String, Set<int>>{};
  final _hidden = <int>{};

  /// Hidden in Steam, but not here.
  final _shown = <int>{};
  SteamCollections _fromSteam = const SteamCollections();

  /// How the collections made here are filled, and the games taken out.
  final _rules = <String, (LibraryFilter, Set<int>)>{};
  Future<void>? _loading;

  /// Changes with every change, for what is worked out from it.
  int version = 0;

  void _changed() {
    version++;
    notifyListeners();
  }

  /// What is known of the games, once anything asked for it.
  Map<int, SteamFacts> facts = const {};
  Future<void>? _learning;
  Set<int> _asked = const {};

  /// Makes [facts] known for [games].
  Future<void> learn(Iterable<Game> games) async {
    final appids = {for (final game in games) ?game.steamId};
    if (_asked.containsAll(appids)) return _learning;
    _asked = {..._asked, ...appids};
    return _learning = () async {
      final known = await _read(_asked);
      if (known.isEmpty) return;
      facts = known;
      _changed();
    }();
  }

  /// When the user got each game, and how many achievements they have of how
  /// many. Both once they were asked for.
  Map<int, int> added = const {};
  Map<int, (int, int)> achieved = const {};

  /// Whether [added] and [achieved] were asked for in the last while.
  final _askedAt = <String, DateTime>{};

  bool _due(String what) {
    final last = _askedAt[what];
    final now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(minutes: 10)) {
      return false;
    }
    _askedAt[what] = now;
    return true;
  }

  Future<void> learnAdded() async {
    if (!_useSteam || !_due('added')) return;
    final known = await _extras.added();
    if (known.isEmpty) return;
    added = known;
    _changed();
  }

  Future<void> learnAchieved(Iterable<Game> games) async {
    if (!_useSteam || !_due('achieved')) return;
    final known = await _extras.achievements({
      for (final game in games)
        if (game.store == 'Steam') ?game.steamId,
    });
    if (known.isEmpty) return;
    achieved = known;
    _changed();
  }

  /// The names of the user's friends, by the number of their account.
  Map<int, String> friends = const {};

  /// The games of those a filter asks for.
  final _owned = <int, Set<int>>{};
  final _hiding = <int>{};

  /// Whether that friend does not show their games.
  bool hidesGames(int friend) => _hiding.contains(friend);

  Future<Map<int, String>> learnFriends() async {
    if (friends.isNotEmpty) return friends;
    final known = await _extras.friends();
    if (known != null && known.isNotEmpty) {
      friends = known;
      _changed();
    }
    return friends;
  }

  /// Asks for the games of the friends in [filter] and in the collections.
  Future<void> learnOwned(LibraryFilter filter) async {
    if (!_useSteam) return;
    final wanted = {
      ...?filter.options[LibraryFilter.friends],
      for (final name in names)
        if (isFilled(name)) ...?filterOf(name)?.options[LibraryFilter.friends],
    };
    for (final friend in wanted) {
      if (_owned.containsKey(friend) || !_due('friend $friend')) continue;
      try {
        final games = await _extras.gamesOf(friend);
        games == null ? _hiding.add(friend) : _owned[friend] = games;
        _changed();
      } catch (_) {
        // Steam is closed.
      }
    }
  }

  bool fits(LibraryFilter filter, Game game) =>
      filter.matches(game, facts[game.steamId], _owned);

  /// Whether some collections need [facts] to know their games.
  bool get fills => _rules.isNotEmpty || _fromSteam.rules.isNotEmpty;

  static int? _appid(Game game) => game.id < 0 ? -game.id : null;

  /// Reads both again, Steam's only when [steam] is used.
  Future<void> load({required bool steam}) async {
    _useSteam = steam;
    await (_loading ??= _open());
    final fresh = steam ? await _steam() : const SteamCollections();
    if (_print(fresh) == _print(_fromSteam)) return;
    _fromSteam = fresh;
    _changed();
  }

  static String _print(SteamCollections all) => jsonEncode([
        [...all.hidden],
        [...all.favorites],
        for (final MapEntry(key: name, value: games) in all.named.entries)
          [name, ...games],
        for (final MapEntry(key: name, value: rule) in all.rules.entries)
          [name, rule.filter, ...rule.removed],
      ]);

  Future<void> _open() async {
    Set<int> ids(Object? raw) =>
        {if (raw is List) for (final id in raw) if (id is int) id};
    try {
      final raw = jsonDecode(await shelvesFile().readAsString());
      if (raw is! Map) return;
      _hidden.addAll(ids(raw['hidden']));
      _shown.addAll(ids(raw['shown']));
      if (raw['collections'] case final Map<dynamic, dynamic> named) {
        named.forEach((name, games) => _own['$name'] = ids(games));
      }
      if (raw['rules'] case final Map<dynamic, dynamic> rules) {
        rules.forEach((name, rule) {
          if (rule is! Map || !_own.containsKey('$name')) return;
          final filter = LibraryFilter.fromSteam(rule['filter']);
          if (filter != null) _rules['$name'] = (filter, ids(rule['removed']));
        });
      }
      _changed();
    } on FileSystemException {
      // Nothing was hidden or collected yet.
    } on FormatException {
      // Kept beside, instead of being replaced by a single change.
      await shelvesFile().copy('${shelvesFile().path}.invalid');
    }
  }

  Future<void> _change(void Function() change) async {
    await (_loading ??= _open());
    change();
    _changed();
    final file = shelvesFile();
    final text = const JsonEncoder.withIndent('  ').convert({
      'hidden': [..._hidden],
      'shown': [..._shown],
      'collections': {
        for (final MapEntry(key: name, value: games) in _own.entries)
          name: [...games],
      },
      if (_rules.isNotEmpty)
        'rules': {
          for (final MapEntry(key: name, value: (filter, removed))
              in _rules.entries)
            name: {
              'filter': filter.toSteam(),
              'removed': [...removed],
            },
        },
    });
    await inTurn(file.path, () => replaceFile(file, '$text\n'));
  }

  bool isHidden(Game game) =>
      _hidden.contains(game.id) ||
      _fromSteam.hidden.contains(_appid(game)) && !_shown.contains(game.id);

  /// Whether Steam's library has a place for it. Games that were only added to
  /// Steam are kept on each computer there, out of reach.
  bool _forSteam(Game game) =>
      _useSteam &&
      game.store == 'Steam' &&
      game.steamOwner == null &&
      (game.steamId ?? 0) > 0;

  /// Shows [now] at once, and goes back when Steam does not take it. False when
  /// it did not.
  Future<bool> _tell(
    SteamCollections now,
    Future<void> Function() tell,
  ) async {
    final before = _fromSteam;
    _fromSteam = now;
    _changed();
    try {
      await tell();
      return true;
    } catch (_) {
      if (identical(_fromSteam, now)) _fromSteam = before;
      _changed();
      return false;
    }
  }

  static final _refused = PlatformExceptionText(
    'Steam did not change it. Open Steam and try again.',
  );

  static Set<int> _with(Set<int>? games, Iterable<int> ids, bool on) =>
      {...?games, if (on) ...ids}..removeAll(on ? const [] : ids);

  Future<void> setHidden(Game game, bool hidden) => hide([game], hidden);

  Future<void> hide(List<Game> games, bool hidden) async {
    final steams = {
      for (final game in games)
        if (_forSteam(game) &&
            _fromSteam.hidden.contains(_appid(game)) != hidden)
          -game.id,
    };
    if (steams.isNotEmpty) {
      await _tell(
        _fromSteam.copyWith(hidden: _with(_fromSteam.hidden, steams, hidden)),
        () => _store.hide(steams, hidden),
      );
    }
    final left = [
      for (final game in games)
        if (isHidden(game) != hidden ||
            _hidden.contains(game.id) ||
            _shown.contains(game.id))
          game,
    ];
    if (left.isEmpty) return;
    await _change(() {
      for (final game in left) {
        _hidden.remove(game.id);
        _shown.remove(game.id);
        if (hidden != _fromSteam.hidden.contains(_appid(game))) {
          (hidden ? _hidden : _shown).add(game.id);
        }
      }
    });
  }

  /// In Tintcade or in Steam.
  bool isFavorite(Game game) =>
      game.favorite || _fromSteam.favorites.contains(_appid(game));

  /// [save] keeps those that Steam does not.
  Future<void> favor(
    List<Game> games,
    bool on,
    Future<void> Function(Game game) save,
  ) async {
    final steams = {
      for (final game in games)
        if (_forSteam(game) &&
            _fromSteam.favorites.contains(_appid(game)) != on)
          -game.id,
    };
    if (steams.isNotEmpty) {
      final done = await _tell(
        _fromSteam.copyWith(
          favorites: _with(_fromSteam.favorites, steams, on),
        ),
        () => _store.favor(steams, on),
      );
      if (!done && !on) throw _refused;
    }
    for (final game in games) {
      if (on ? !isFavorite(game) : game.favorite) {
        await save(game.copyWith(favorite: on));
      }
    }
  }

  /// The collections made here.
  List<String> get own => _own.keys.toList()..sort(_byName);

  /// All of them.
  List<String> get names =>
      {..._own.keys, ..._fromSteam.named.keys}.toList()..sort(_byName);

  static int _byName(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());

  bool contains(String name, Game game) {
    if (inSteam(name, game)) return true;
    if (_own[name]?.contains(game.id) ?? false) return true;
    final rule = _rules[name];
    return rule != null &&
        !rule.$2.contains(game.id) &&
        fits(rule.$1, game);
  }

  bool inSteam(String name, Game game) {
    final appid = _appid(game);
    if (appid == null) return false;
    if (_fromSteam.named[name]?.contains(appid) ?? false) return true;
    final rule = _fromSteam.rules[name];
    return rule != null &&
        game.store == 'Steam' &&
        game.steamOwner == null &&
        !rule.removed.contains(appid) &&
        switch (_filterOf(name)) {
          final filter? => fits(filter, game),
          _ => false,
        };
  }

  /// Read once for each rule.
  final _filters = Expando<LibraryFilter>();

  LibraryFilter? _filterOf(String name) {
    final rule = _fromSteam.rules[name]?.filter;
    if (rule == null) return null;
    return _filters[rule] ??= LibraryFilter.fromSteam(rule);
  }

  bool isSteams(String name) => _fromSteam.named.containsKey(name);

  /// Whether a rule fills it.
  bool isFilled(String name) =>
      _rules.containsKey(name) || _fromSteam.rules.containsKey(name);

  /// That rule, unless it cannot be read.
  LibraryFilter? filterOf(String name) => _filterOf(name) ?? _rules[name]?.$1;

  /// Why nothing can be called [name], or null when it can.
  String? problemWith(String name, {String? before}) {
    final wanted = name.trim().toLowerCase();
    if (wanted.isEmpty) return 'Give it a name.';
    // Steam's own.
    if (const {'favorites', 'hidden', 'uncategorized'}.contains(wanted)) {
      return 'Steam uses this name itself.';
    }
    if (names.any((other) => other != before && other.toLowerCase() == wanted)) {
      return 'There already is a collection with this name.';
    }
    return null;
  }

  /// Also makes the collection when there is none.
  Future<void> put(String name, Game game, bool on) => putAll(name, [game], on);

  Future<void> putAll(String name, List<Game> games, bool on) async {
    final steams = {
      for (final game in games)
        if (_forSteam(game) && inSteam(name, game) != on) -game.id,
    };
    if (steams.isNotEmpty) {
      final rule = _fromSteam.rules[name];
      final done = await _tell(
        _fromSteam.copyWith(
          named: {
            ..._fromSteam.named,
            name: _with(_fromSteam.named[name], steams, on),
          },
          rules: {
            ..._fromSteam.rules,
            if (rule != null)
              name: (
                filter: rule.filter,
                removed: _with(rule.removed, steams, !on),
              ),
          },
        ),
        () => _store.put(name, steams, on),
      );
      if (!done && !on) throw _refused;
    }
    final left = [
      for (final game in games)
        if (contains(name, game) != on) game,
    ];
    if (left.isEmpty && names.contains(name)) return;
    await _change(() {
      final own = _own[name] ??= {};
      final removed = _rules[name]?.$2;
      for (final game in left) {
        on ? own.add(game.id) : own.remove(game.id);
        on ? removed?.remove(game.id) : removed?.add(game.id);
      }
    });
  }

  /// A new collection: with [games], filled by [filter] or still empty. Steam
  /// gets it when it is open.
  Future<void> create(
    String name, {
    List<Game> games = const [],
    LibraryFilter? filter,
  }) async {
    var made = false;
    if (_useSteam && (filter != null || games.isEmpty || games.any(_forSteam))) {
      made = await _tell(
        _fromSteam.copyWith(
          named: {..._fromSteam.named, name: const {}},
          rules: {
            ..._fromSteam.rules,
            if (filter != null)
              name: (filter: filter.toSteam(), removed: const {}),
          },
        ),
        () => filter == null
            ? _store.put(name, const {}, true)
            : _store.fill(name, filter.toSteam()),
      );
    }
    if (!made) {
      await _change(() {
        _own[name] ??= {};
        if (filter != null) _rules[name] = (filter, {});
      });
    }
    if (games.isNotEmpty) await putAll(name, games, true);
  }

  Future<void> rename(String name, String to) async {
    if (name == to) return;
    Map<String, T> moved<T>(Map<String, T> all) => {
          for (final entry in all.entries)
            entry.key == name ? to : entry.key: entry.value,
        };
    if (isSteams(name)) {
      final done = await _tell(
        _fromSteam.copyWith(
          named: moved(_fromSteam.named),
          rules: moved(_fromSteam.rules),
        ),
        () => _store.rename(name, to),
      );
      if (!done) throw _refused;
    }
    if (!_own.containsKey(name)) return;
    await _change(() {
      _own[to] = _own.remove(name)!;
      if (_rules.remove(name) case final rule?) _rules[to] = rule;
    });
  }

  /// Lets [filter] fill it from now on. With null it keeps those of [games]
  /// that are in it now, and no others come.
  Future<void> fill(
    String name,
    LibraryFilter? filter, {
    List<Game> games = const [],
  }) async {
    final now = [
      for (final game in games)
        if (contains(name, game)) game,
    ];
    if (isSteams(name)) {
      final keep = {
        for (final game in now)
          if (inSteam(name, game)) -game.id,
      };
      final before = _fromSteam.rules[name];
      final done = await _tell(
        _fromSteam.copyWith(
          named: {
            ..._fromSteam.named,
            if (filter == null)
              name: {...?_fromSteam.named[name], ...keep},
          },
          rules: {
            for (final entry in _fromSteam.rules.entries)
              if (entry.key != name) entry.key: entry.value,
            if (filter != null)
              name: (
                filter: filter.toSteam(),
                removed: before?.removed ?? const {},
              ),
          },
        ),
        () => _store.fill(name, filter?.toSteam(), keep: keep),
      );
      if (!done) throw _refused;
      return;
    }
    await _change(() {
      if (filter != null) {
        _rules[name] = (filter, _rules[name]?.$2 ?? {});
        return;
      }
      _rules.remove(name);
      _own[name] = {...?_own[name], for (final game in now) game.id};
    });
  }

  /// In Steam as well, when it is one of Steam's.
  Future<void> delete(String name) async {
    Map<String, T> without<T>(Map<String, T> all) => {
          for (final entry in all.entries)
            if (entry.key != name) entry.key: entry.value,
        };
    if (isSteams(name)) {
      final done = await _tell(
        _fromSteam.copyWith(
          named: without(_fromSteam.named),
          rules: without(_fromSteam.rules),
        ),
        () => _store.delete(name),
      );
      if (!done) throw _refused;
    }
    if (_own.containsKey(name)) {
      await _change(() {
        _own.remove(name);
        _rules.remove(name);
      });
    }
  }
}

final shelves = Shelves();
