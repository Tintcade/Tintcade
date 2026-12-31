part of '../steam.dart';

/// Decodes Steam's binary KeyValues. [strings] is the shared key table newer
/// app caches use instead of spelling every key out.
class _BinaryVdf {
  _BinaryVdf(this.bytes, this.offset, [this.strings]);

  final Uint8List bytes;
  final List<String>? strings;
  int offset;

  late final ByteData _data = ByteData.sublistView(bytes);

  int uint32() {
    final value = _data.getUint32(offset, Endian.little);
    offset += 4;
    return value;
  }

  String text() {
    final end = bytes.indexOf(0, offset);
    if (end < 0) throw const FormatException('Unterminated text');
    final value = utf8.decode(
      Uint8List.sublistView(bytes, offset, end),
      allowMalformed: true,
    );
    offset = end + 1;
    return value;
  }

  Map<String, dynamic> object() {
    final out = <String, dynamic>{};
    while (true) {
      final type = bytes[offset++];
      if (type == 8) return out;
      final table = strings;
      final key = table == null ? text() : table[uint32()];
      switch (type) {
        case 0:
          out[key] = object();
        case 1:
          out[key] = text();
        case 2:
          out[key] = _data.getInt32(offset, Endian.little);
          offset += 4;
        case 3:
          out[key] = _data.getFloat32(offset, Endian.little);
          offset += 4;
        case 7 || 10:
          out[key] = _data.getInt64(offset, Endian.little);
          offset += 8;
        default:
          throw FormatException('Unknown value type $type');
      }
    }
  }
}

typedef SteamAppInfo = ({
  String name,
  String type,
  bool vac,
  bool linux,

  /// The game's folder in a Steam library, or empty.
  String installDir,
});

const _appInfoSharded = 0x0756442a;
const _appInfoTable = 0x07564429;
const _appInfoPlain = 0x07564428;

/// Names and types from one of Steam's app caches: a shard out of
/// `appcache/appinfo/`, or the single `appinfo.vdf` older clients write.
Map<int, SteamAppInfo> parseSteamAppInfo(Uint8List bytes) {
  final out = <int, SteamAppInfo>{};
  _eachSteamApp(bytes, (appid, app) {
    final common = _asMap(app['common']);
    final name = _nonEmpty(common['name']);
    if (name == null) return;
    out[appid] = (
      name: name,
      type: '${common['type'] ?? ''}'.toLowerCase(),
      // The store's "Valve Anti-Cheat enabled".
      vac: _asInt(_asMap(common['category'])['category_8']) == 1,
      linux: '${common['oslist'] ?? ''}'.split(',').contains('linux'),
      installDir: '${_asMap(app['config'])['installdir'] ?? ''}',
    );
  });
  return out;
}

void _eachSteamApp(
  Uint8List bytes,
  void Function(int appid, Map<String, dynamic> app) found, {
  bool Function(int appid)? wanted,
}) {
  final data = ByteData.sublistView(bytes);
  int u32(int offset) => data.getUint32(offset, Endian.little);

  void add(int appid, int offset, List<String>? strings) {
    if (wanted != null && !wanted(appid)) return;
    try {
      found(
        appid,
        _asMap(_BinaryVdf(bytes, offset, strings).object()['appinfo']),
      );
    } catch (_) {
      // One damaged entry must not hide the others.
    }
  }

  List<String> table(int offset, int count) {
    final reader = _BinaryVdf(bytes, offset);
    return [for (var i = 0; i < count; i++) reader.text()];
  }

  if (bytes.length < 16) return;
  final magic = u32(0);
  if (magic == _appInfoSharded) {
    const header = 44, entry = 80, checksum = 20;
    final strings = header + u32(20);
    final values = strings + u32(28);
    final keys = table(strings, u32(24));
    for (var i = 0; i < u32(16); i++) {
      final at = header + i * entry;
      add(u32(at), values + u32(at + 4) + checksum, keys);
    }
  } else if (magic == _appInfoTable || magic == _appInfoPlain) {
    var at = 8;
    List<String>? keys;
    if (magic == _appInfoTable) {
      final strings = data.getInt64(8, Endian.little);
      keys = table(strings + 4, u32(strings));
      at = 16;
    }
    while (u32(at) != 0) {
      // Eight bytes of id and size, then 60 of checksums and dates.
      add(u32(at), at + 68, keys);
      at += 8 + u32(at + 4);
    }
  }
}

/// The apps in every package this Steam install has a licence for. True marks
/// one that came from a purchase, key or gift rather than a free download.
Map<int, bool> parseSteamPackages(Uint8List bytes) {
  final out = <int, bool>{};
  final reader = _BinaryVdf(bytes, 0);
  final magic = reader.uint32();
  if (magic != 0x06565528 && magic != 0x06565527) return out;
  reader.offset = 8;
  while (true) {
    final id = reader.uint32();
    if (id == 0xffffffff) return out;
    // Checksum and change number, plus an access token in newer files.
    reader.offset += magic == 0x06565528 ? 32 : 24;
    final package = _asMap(reader.object()['$id']);
    const freeOnDemand = 12;
    final paid = id != 0 && _asInt(package['billingtype']) != freeOnDemand;
    for (final app in _asMap(package['appids']).values) {
      final appid = _asInt(app);
      if (appid != null) out[appid] = paid || (out[appid] ?? false);
    }
  }
}

List<File> _appInfoFiles(String root) {
  final caches = <File>[File('$root/appcache/appinfo.vdf')];
  try {
    caches.addAll(
      Directory('$root/appcache/appinfo').listSync().whereType<File>(),
    );
  } catch (_) {}
  return caches;
}

Map<int, SteamAppInfo> _readSteamApps(String root) {
  final apps = <int, SteamAppInfo>{};
  for (final file in _appInfoFiles(root)) {
    try {
      apps.addAll(parseSteamAppInfo(file.readAsBytesSync()));
    } catch (_) {}
  }
  return apps;
}

/// The owned games Steam's own files can vouch for, without asking Steam.
///
/// Packages are not tied to an account, so when several people use this Steam
/// only the games [accountId] has a record of are certain.
List<SteamGame> readSteamLocalLibrary(
  String root,
  String accountId, {
  List<SteamGame> known = const [],
}) =>
    _ownedGames(_readLibraryFiles(root), accountId, known).games;

/// What the files can vouch for, and [asides] only the running Steam can.
typedef _FoundGames = ({List<SteamGame> games, List<SteamGame> asides});

typedef _LibraryFiles = ({
  Map<int, bool>? packages,
  Map<int, SteamAppInfo> apps,
  Map<String, Map<int, SteamPlayed?>> played,
});

_LibraryFiles _readLibraryFiles(String root) {
  final packagesFile = File('$root/appcache/packageinfo.vdf');
  Map<int, bool>? packages;
  try {
    packages = parseSteamPackages(packagesFile.readAsBytesSync());
  } catch (_) {}
  final apps = _readSteamApps(root);

  final played = <String, Map<int, SteamPlayed?>>{};
  try {
    for (final user in Directory('$root/userdata').listSync()) {
      final id = user.path.split('/').last;
      final file = File('${user.path}/config/localconfig.vdf');
      if (id == '0' || !file.existsSync()) continue;
      played[id] = parseSteamLocalApps(file.readAsStringSync());
    }
  } catch (_) {}
  return (packages: packages, apps: apps, played: played);
}

_FoundGames _ownedGames(
  _LibraryFiles files,
  String accountId,
  List<SteamGame> known,
) {
  final (:packages, :apps, :played) = files;
  final mine = played[accountId] ?? const {};
  final onlyAccount = played.keys.every((id) => id == accountId);

  final out = <int, SteamGame>{};
  final asides = <int, SteamGame>{};
  void add(int appid, String name, {bool sure = true}) {
    final stats = mine[appid];
    (sure ? out : asides)[appid] = SteamGame(
      appid: appid,
      name: name,
      playtimeMinutes: stats?.minutes ?? 0,
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      lastPlayedAt: stats?.lastPlayedAt,
    );
  }

  for (final MapEntry(key: appid, value: paid)
      in (packages ?? const <int, bool>{}).entries) {
    final app = apps[appid];
    if (app == null || _steamToolName(app.name)) continue;
    if (!const {'game', 'application', 'beta', 'demo'}.contains(app.type)) {
      continue;
    }
    final owned = paid
        ? mine.containsKey(appid) || (onlyAccount && app.type == 'game')
        : mine[appid] != null;
    // A free game that was never started leaves no record.
    add(appid, app.name, sure: owned);
  }
  // Found by an earlier version or run. A refund takes the licence away.
  for (final game in known) {
    if (out.containsKey(game.appid)) continue;
    asides.remove(game.appid);
    add(
      game.appid,
      apps[game.appid]?.name ?? game.name,
      sure: packages == null || packages.containsKey(game.appid),
    );
  }
  return (games: out.values.toList(), asides: asides.values.toList());
}
