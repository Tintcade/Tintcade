part of '../steam.dart';

/// Which games the user put where in Steam's own library.
class SteamCollections {
  const SteamCollections({
    this.named = const {},
    this.hidden = const {},
    this.favorites = const {},
    this.rules = const {},
  });

  /// The games put into each by hand.
  final Map<String, Set<int>> named;
  final Set<int> hidden;
  final Set<int> favorites;

  /// How Steam fills some of them, and the games taken out again.
  final Map<String, SteamRule> rules;

  SteamCollections copyWith({
    Map<String, Set<int>>? named,
    Set<int>? hidden,
    Set<int>? favorites,
    Map<String, SteamRule>? rules,
  }) =>
      SteamCollections(
        named: named ?? this.named,
        hidden: hidden ?? this.hidden,
        favorites: favorites ?? this.favorites,
        rules: rules ?? this.rules,
      );
}

typedef SteamRule = ({Map<String, dynamic> filter, Set<int> removed});

const _collectionKey = 'user-collections.';

/// The part of Steam's cloud its library is in.
const _collectionSpace = 1;

SteamCollections _collectionsOf(Iterable<Map<String, dynamic>> values) {
  final named = <String, Set<int>>{};
  final rules = <String, SteamRule>{};
  var hidden = <int>{};
  var favorites = <int>{};
  Set<int> ids(Object? raw) =>
      {for (final appid in _asList(raw) ?? const []) ?_asInt(appid)};
  for (final value in values) {
    final games = ids(value['added']);
    final name = _nonEmpty(value['name']);
    if (value['id'] == 'hidden') {
      hidden = games;
    } else if (value['id'] == 'favorite') {
      favorites = games;
    } else if (name != null) {
      (named[name] ??= {}).addAll(games);
      if (value['filterSpec'] case final Map<dynamic, dynamic> filter) {
        rules[name] = (
          filter: Map<String, dynamic>.from(filter),
          removed: ids(value['removed']),
        );
      }
    }
  }
  return SteamCollections(
    named: named,
    hidden: hidden,
    favorites: favorites,
    rules: rules,
  );
}

/// Null for a deleted one, which is only `false`.
Map<String, dynamic>? _collection(Object? text) {
  if (text is! String) return null;
  try {
    final value = jsonDecode(text);
    return value is Map ? Map<String, dynamic>.from(value) : null;
  } on FormatException {
    return null;
  }
}

/// Reads what Steam keeps of its collections, a list of keys with JSON in them.
SteamCollections parseSteamCollections(String text) => _collectionsOf([
      for (final entry in _asList(jsonDecode(text)) ?? const [])
        if (entry is List &&
            entry.length > 1 &&
            '${entry[0]}'.startsWith(_collectionKey) &&
            _asMap(entry[1])['is_deleted'] != true)
          ?_collection(_asMap(entry[1])['value']),
    ]);

/// The collections of the account the running Steam uses. Its library is only
/// a web page, so they are read and written where that page does it: in the
/// user's own storage at Steam. Every computer of theirs gets the change.
class SteamCollectionStore {
  const SteamCollectionStore([this._call = SteamService.call]);

  final SteamServiceCall _call;

  Future<({int version, Map<String, Map<String, dynamic>> values})>
      _download() async {
    final reply = await _call('CloudConfigStore.Download', {
      1: [
        {1: _collectionSpace},
      ],
    });
    for (final space in reply.messages(1)) {
      if (space.number(1) != _collectionSpace) continue;
      return (
        version: space.number(2),
        values: {
          for (final entry in space.messages(3))
            if (entry.text(1).startsWith(_collectionKey) &&
                entry.number(2) == 0)
              entry.text(1): ?_collection(entry.text(3)),
        },
      );
    }
    throw PlatformExceptionText('Steam did not send your collections.');
  }

  Future<SteamCollections> read() async =>
      _collectionsOf((await _download()).values.values);

  Future<void> _write(int version, String key, Map<String, dynamic>? value) =>
      _call('CloudConfigStore.Upload', {
        1: [
          {
            1: _collectionSpace,
            2: version,
            3: {
              1: key,
              if (value == null) 2: true else 3: jsonEncode(value),
              4: _unixNow(),
            },
          },
        ],
      });

  static bool Function(Map<String, dynamic> value) _called(String name) =>
      (value) =>
          value['id'] != 'hidden' &&
          value['id'] != 'favorite' &&
          value['name'] == name;

  static Map<String, dynamic> _new(String name) {
    final random = math.Random.secure();
    final id = 'uc-${base64Encode([
          for (var i = 0; i < 9; i++) random.nextInt(256),
        ])}';
    return {'id': id, 'name': name, 'added': [], 'removed': []};
  }

  /// Puts [appids] into the collection called [name] or takes them out, and
  /// makes the collection when there is none. Everything else in it stays.
  Future<void> put(String name, Set<int> appids, bool on) => _change(
        _called(name),
        on ? () => _new(name) : null,
        (value) => _move(value, appids, on),
      );

  Future<void> hide(Set<int> appids, bool on) =>
      _putSystem('hidden', 'Hidden', appids, on);

  Future<void> favor(Set<int> appids, bool on) =>
      _putSystem('favorite', 'Favorites', appids, on);

  Future<void> _putSystem(String id, String name, Set<int> appids, bool on) =>
      _change(
        (value) => value['id'] == id,
        on ? () => {'id': id, 'name': name, 'added': [], 'removed': []} : null,
        (value) => _move(value, appids, on),
      );

  static void _move(Map<String, dynamic> value, Set<int> appids, bool on) {
    List<Object?> without(String list) => [
          for (final id in _asList(value[list]) ?? const [])
            if (!appids.contains(_asInt(id))) id,
        ];
    value['added'] = [...without('added'), if (on) ...appids];
    value['removed'] = [
      ...without('removed'),
      // Its rule would bring the games back.
      if (!on && value['filterSpec'] != null) ...appids,
    ];
  }

  Future<void> rename(String name, String to) =>
      _change(_called(name), null, (value) => value['name'] = to);

  /// Lets [filter] fill the collection, or only what is put into it when null.
  /// [keep] then stays in it.
  Future<void> fill(
    String name,
    Map<String, dynamic>? filter, {
    Set<int> keep = const {},
  }) =>
      _change(_called(name), () => _new(name), (value) {
        if (filter != null) {
          value['filterSpec'] = filter;
          return;
        }
        value.remove('filterSpec');
        value['removed'] = [];
        _move(value, keep, true);
      });

  Future<void> delete(String name) =>
      _change(_called(name), null, (_) {}, gone: true);

  /// Changes the first one that is [wanted], or a new one from [make].
  Future<void> _change(
    bool Function(Map<String, dynamic> value) wanted,
    Map<String, dynamic> Function()? make,
    void Function(Map<String, dynamic> value) change, {
    bool gone = false,
  }) =>
      inTurn('steam collections', () async {
        // Read right before, so nothing done elsewhere is lost.
        final (:version, :values) = await _download();
        final known =
            values.entries.where((entry) => wanted(entry.value)).firstOrNull;
        if (known == null && make == null) return;
        final value = {...known?.value ?? make!()};
        change(value);
        // How Steam's library names them.
        final key = known?.key ??
            '$_collectionKey${'${value['id']}'.replaceAll('%', '**').replaceAll('/', '*+')}';
        await _write(version, key, gone ? null : value);
      });
}

/// What was read last, and whose it is.
(String?, SteamCollections)? _collectionsSeen;

/// From the running Steam, or what its library left on this computer.
Future<SteamCollections> steamCollections({
  SteamCollectionStore store = const SteamCollectionStore(),
}) async {
  final root = await _currentSteamRoot();
  final account = root == null ? null : activeSteamLocalAccount(root).accountId;
  try {
    final read = await store.read();
    _collectionsSeen = (account, read);
    return read;
  } on PlatformExceptionText {
    // Steam is closed.
  }
  if (_collectionsSeen case (final whose, final seen) when whose == account) {
    return seen;
  }
  if (account != null) {
    try {
      return parseSteamCollections(await File(
        '$root/userdata/$account/config/cloudstorage/'
        'cloud-storage-namespace-1.json',
      ).readAsString());
    } on FileSystemException {
      // Nobody opened the library in this Steam yet.
    } on FormatException {
      logOverlay('collections: unreadable');
    }
  }
  return const SteamCollections();
}
