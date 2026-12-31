part of '../steam.dart';

/// Playtime and last start of one game, as Steam's own client recorded them.
typedef SteamPlayed = ({int minutes, int? lastPlayedAt});

/// The `userdata/<account>/config` folder of the account Steam is signed in to.
Directory? steamLocalUserConfig(String root) {
  final active = activeSteamLocalAccount(root);
  if (active.accountId == null) return null;
  final dir = Directory('$root/userdata/${active.accountId}/config');
  return dir.existsSync() ? dir : null;
}

Future<String?> currentSteamRoot() => _currentSteamRoot();

Future<String?> _currentSteamRoot() async {
  final config = await loadConfig();
  return config.startup.steamSource == steamSourceExisting
      ? findExistingSteamRoot()
      : steamClient.home.path;
}

Future<Directory?> _currentUserConfig() async {
  try {
    final root = await _currentSteamRoot();
    if (root == null) return null;
    return steamLocalUserConfig(root);
  } catch (_) {
    return null;
  }
}

Future<Map<int, SteamPlayed>> localSteamPlayed() async {
  final dir = await _currentUserConfig();
  if (dir == null) return const {};
  try {
    return await _readPlayed('${dir.path}/localconfig.vdf');
  } catch (_) {
    return const {};
  }
}

// Separate, so the isolate gets nothing but the path.
Future<Map<int, SteamPlayed>> _readPlayed(String path) =>
    Isolate.run(() => parseSteamPlayed(File(path).readAsStringSync()));

Map<int, SteamPlayed> parseSteamPlayed(String text) => {
      for (final entry in parseSteamLocalApps(text).entries)
        entry.key: ?entry.value,
    };

/// Every app an account has a record of; null when it was never played.
Map<int, SteamPlayed?> parseSteamLocalApps(String text) {
  dynamic node = parseSteamVdf(text);
  for (final key in ['UserLocalConfigStore', 'Software', 'Valve', 'Steam', 'apps']) {
    if (node is! Map) return const {};
    // Steam is not consistent about the case of these keys.
    node = node.entries
        .where((entry) => '${entry.key}'.toLowerCase() == key.toLowerCase())
        .firstOrNull
        ?.value;
  }
  if (node is! Map) return const {};
  final apps = <int, SteamPlayed?>{};
  for (final entry in node.entries) {
    final appid = int.tryParse('${entry.key}');
    final values = entry.value;
    if (appid == null || values is! Map) continue;
    final minutes = int.tryParse('${values['Playtime']}') ?? 0;
    final last = int.tryParse('${values['LastPlayed']}') ?? 0;
    // Steam writes one day after 1970 when it does not know the date.
    final lastPlayedAt = last > 86400 ? last : null;
    apps[appid] = minutes <= 0 && lastPlayedAt == null
        ? null
        : (minutes: minutes, lastPlayedAt: lastPlayedAt);
  }
  return apps;
}

Future<SteamAchievementData?> localSteamAchievements(int appid) async {
  final dir = await _currentUserConfig();
  if (dir == null) return null;
  try {
    return parseSteamLibraryAchievements(
      await File('${dir.path}/librarycache/$appid.json').readAsString(),
    );
  } catch (_) {
    return null;
  }
}

/// Reads the achievements Steam cached for a game's library page. The file is
/// a list of `[name, {data}]` pairs.
SteamAchievementData? parseSteamLibraryAchievements(String text) {
  final raw = jsonDecode(text);
  if (raw is! List) return null;
  Map<String, dynamic> data = const {};
  for (final pair in raw) {
    if (pair is List && pair.length > 1 && pair[0] == 'achievements') {
      data = _asMap(_asMap(pair[1])['data']);
    }
  }
  final total = _asInt(data['nTotal']) ?? 0;
  if (total <= 0) return null;
  final items = <String, GameAchievement>{};
  for (final list in ['vecHighlight', 'vecAchievedHidden', 'vecUnachieved']) {
    for (final value in _asList(data[list]) ?? const []) {
      final item = _asMap(value);
      final id = _nonEmpty(item['strID']);
      if (id == null) continue;
      final unlocked = item['bAchieved'] == true;
      final hidden = item['bHidden'] == true;
      items[id] ??= GameAchievement(
        id: id,
        title: _nonEmpty(item['strName']) ?? 'Achievement',
        description: hidden && !unlocked
            ? 'Hidden achievement'
            : _nonEmpty(item['strDescription']) ?? '',
        icon: _localAchievementIcon(_nonEmpty(item['strImage'])),
        unlocked: unlocked,
        unlockedAt: unlocked ? _achievementDate(item['rtUnlocked']) : null,
        hidden: hidden,
        store: 'Steam',
      );
    }
  }
  return SteamAchievementData(
    unlocked: (_asInt(data['nAchieved']) ?? 0).clamp(0, total),
    total: total,
    items: items.values.toList(),
  );
}

/// Steam points at a host only its own browser can open.
String? _localAchievementIcon(String? url) {
  final file = url == null
      ? null
      : RegExp(r'/achievements/(\d+/[\w.-]+)$').firstMatch(url)?.group(1);
  if (file != null) return '$steamAchievementIcons/$file';
  return url != null && url.startsWith('https://') ? url : null;
}

/// When achievements were unlocked, in seconds since 1970, by game, as the
/// client under [root] keeps it for the account it is signed in to.
Future<Map<int, List<int>>> readSteamUnlocks(String root) => Isolate.run(() {
      final account = activeSteamLocalAccount(root).accountId;
      final found = <int, List<int>>{};
      final name = RegExp('^UserGameStats_${account}_(\\d+)\\.bin\$');
      try {
        for (final file in Directory('$root/appcache/stats').listSync()) {
          final appid = int.tryParse(
            name.firstMatch(file.uri.pathSegments.last)?[1] ?? '',
          );
          if (appid == null || file is! File) continue;
          try {
            final stats = _BinaryVdf(file.readAsBytesSync(), 0).object();
            final times = [
              for (final stat in _asMap(stats['cache']).values)
                for (final time
                    in _asMap(_asMap(stat)['AchievementTimes']).values)
                  if ((_asInt(time) ?? 0) > 0) _asInt(time)!,
            ];
            if (times.isNotEmpty) found[appid] = times;
          } catch (_) {
            // Steam is writing it right now.
          }
        }
      } on FileSystemException {
        // No game with achievements was played here.
      }
      return found;
    });
