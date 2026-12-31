part of '../steam.dart';

Map<String, dynamic>? _steamSearchCache;

Map<String, dynamic> _searchCache() {
  if (_steamSearchCache != null) return _steamSearchCache!;
  try {
    final file = steamSearchCacheFile();
    if (file.existsSync()) {
      final raw = jsonDecode(file.readAsStringSync());
      if (raw is Map) {
        return _steamSearchCache = Map<String, dynamic>.from(raw);
      }
    }
  } catch (_) {}
  return _steamSearchCache = <String, dynamic>{};
}

/// Returns null when the title is not in the cache. Returns 0 after a miss.
int? cachedSteamStoreMatch(String title) {
  final key = steamTitleKey(title);
  if (key.isEmpty) return null;
  final map = _searchCache();
  if (!map.containsKey(key)) return null;
  final value = map[key];
  if (value is! int) return null;
  if (value > 0) return value;
  // A miss is the day it was found, below zero. Older versions kept a bare 0,
  // also when Steam had only refused to look.
  final day = _unixNow() ~/ 86400;
  return value < 0 && day + value < 30 ? 0 : null;
}

Future<void> _saveSearchCache() async {
  try {
    final file = steamSearchCacheFile();
    await inTurn(
      file.path,
      () => replaceFile(file, jsonEncode(_searchCache())),
    );
  } catch (_) {}
}

/// Finds a Steam store app by exact normalized title and caches the result.
Future<int?> matchSteamStoreTitle(String title) async {
  final key = steamTitleKey(title);
  if (key.isEmpty) return null;
  final cached = cachedSteamStoreMatch(title);
  if (cached != null) return cached > 0 ? cached : null;
  int? found;
  try {
    final url =
        'https://store.steampowered.com/api/storesearch/?term=${Uri.encodeQueryComponent(title)}&cc=US&l=en';
    final (status, body) = await _httpGetWithStatus(
      url,
      timeout: const Duration(seconds: 8),
    );
    final root = status == 200 ? _decodeJson(body) : null;
    final items = root is Map ? root['items'] : null;
    // Steam refused to look, which says nothing about the game.
    if (items is! List) return null;
    for (final item in items) {
      if (item is! Map || item['type'] != 'app') continue;
      final id = item['id'];
      final name = item['name'];
      if (id is int && id > 0 && name is String && steamTitleKey(name) == key) {
        found = id;
        break;
      }
    }
  } catch (_) {
    return null;
  }
  _searchCache()[key] = found ?? -(_unixNow() ~/ 86400);
  await _saveSearchCache();
  return found;
}

String? iconFromHash(int appid, String hash) {
  final trimmed = hash.trim();
  if (trimmed.isEmpty) return null;
  final file = (trimmed.endsWith('.jpg') || trimmed.endsWith('.png'))
      ? trimmed
      : '$trimmed.jpg';
  return '$steamIcons/$appid/$file';
}

