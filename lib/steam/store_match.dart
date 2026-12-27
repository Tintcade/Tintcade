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
  return value is int && value > 0 ? value : 0;
}

Future<void> _saveSearchCache() async {
  try {
    final file = steamSearchCacheFile();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(_searchCache()));
    await temp.rename(file.path);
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
    final body = await _httpGet(
      url,
      timeout: const Duration(seconds: 8),
    );
    dynamic root;
    try {
      root = _decodeJson(body);
    } catch (_) {
      root = null;
    }
    final items = root is Map ? root['items'] : null;
    if (items is List) {
      for (final item in items) {
        if (item is! Map || item['type'] != 'app') continue;
        final id = item['id'];
        final name = item['name'];
        if (id is int && id > 0 && name is String && steamTitleKey(name) == key) {
          found = id;
          break;
        }
      }
    }
  } catch (_) {
    return null;
  }
  _searchCache()[key] = found ?? 0;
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

