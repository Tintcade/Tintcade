part of '../steam.dart';

int _unixNow() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

Future<_SteamCache?> _readCache(File path) async {
  try {
    final text = await path.readAsString();
    final cache = _SteamCache.fromJson(jsonDecode(text));
    if (cache.version != cacheVersion) return null;
    return cache;
  } catch (_) {
    return null;
  }
}

Future<void> _writeCache(File path, _SteamCache cache) async {
  try {
    await path.parent.create(recursive: true);
    final json = jsonEncode(cache.toJson());
    final temp = File('${path.path}.tmp');
    await temp.writeAsString(json);
    await temp.rename(path.path);
  } catch (e) {
    throw PlatformExceptionText('Could not save the Steam cache: $e');
  }
}

Future<_SteamCache> _cacheForAccount(File path, String accountId) async {
  final cache = await _readCache(path);
  if (cache != null && cache.accountId == accountId) return cache;
  return _SteamCache(accountId: accountId);
}

File _asideCache(File path, String id) =>
    File('${path.parent.path}/steam-cache-$id.json');

/// Puts [accountId]'s cache in place and sets the previous account's aside.
Future<void> _selectCache(File path, String accountId) async {
  final current = await _readCache(path);
  if (current?.accountId == accountId) return;
  try {
    if (current != null && current.accountId.isNotEmpty) {
      await path.rename(_asideCache(path, current.accountId).path);
    }
    final saved = _asideCache(path, accountId);
    if (await saved.exists()) await saved.rename(path.path);
  } on FileSystemException {
    // Only a cache; it is filled again.
  }
}

Future<void> _storeGamesCache(
  File path,
  String accountId,
  List<SteamGame> games,
) async {
  final cache = await _cacheForAccount(path, accountId);
  cache.version = cacheVersion;
  cache.games = List<SteamGame>.from(games);
  await _writeCache(path, cache);
}

Future<List<SteamGame>> _cachedGames(File path, String accountId) async {
  final cache = await _readCache(path);
  if (cache == null || cache.accountId != accountId) return [];
  return cache.games;
}

Future<SteamDetails?> _cachedDetails(
  File path,
  String accountId,
  int appid,
  Duration? maxAge,
) async {
  if (accountId.isEmpty) return null;
  final cache = await _readCache(path);
  if (cache == null || cache.accountId != accountId) return null;
  final entry = cache.details[appid.toString()];
  if (entry == null) return null;
  if (maxAge != null &&
      _unixNow() - entry.fetchedAt > maxAge.inSeconds) {
    return null;
  }
  return SteamDetails.fromJson(entry.details.toJson());
}

Future<void> _storeDetailsCache(
  File path,
  String accountId,
  int appid,
  SteamDetails details,
) async {
  if (accountId.isEmpty) return;
  final cache = await _cacheForAccount(path, accountId);
  cache.version = cacheVersion;
  cache.details[appid.toString()] =
      _CachedDetails(fetchedAt: _unixNow(), details: details);
  await _writeCache(path, cache);
}

