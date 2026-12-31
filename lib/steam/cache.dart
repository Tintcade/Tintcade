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
    await inTurn(path.path, () => replaceFile(path, jsonEncode(cache.toJson())));
  } catch (e) {
    throw PlatformExceptionText('Could not save the Steam cache: $e');
  }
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
  await _writeCache(path, _SteamCache(accountId: accountId, games: games));
}

Future<List<SteamGame>> _cachedGames(File path, String accountId) async {
  final cache = await _readCache(path);
  if (cache == null || cache.accountId != accountId) return [];
  return cache.games;
}

/// How many games keep what was read about them.
const _maxCachedDetails = 300;

File _detailsFile(String accountId, int appid) =>
    File('${steamDetailsDir().path}/$accountId-$appid.json');

Future<SteamDetails?> _cachedDetails(
  String accountId,
  int appid,
  Duration? maxAge,
) async {
  if (accountId.isEmpty) return null;
  try {
    final raw = _asMap(jsonDecode(
      await _detailsFile(accountId, appid).readAsString(),
    ));
    final fetchedAt = _asInt(raw['fetchedAt']) ?? 0;
    if (maxAge != null && _unixNow() - fetchedAt > maxAge.inSeconds) {
      return null;
    }
    return SteamDetails.fromJson(raw['details']);
  } catch (_) {
    return null;
  }
}

Future<void> _storeDetailsCache(
  String accountId,
  int appid,
  SteamDetails details,
) async {
  if (accountId.isEmpty) return;
  await replaceFile(
    _detailsFile(accountId, appid),
    jsonEncode({'fetchedAt': _unixNow(), 'details': details.toJson()}),
  );
  final files = <({File file, DateTime at})>[
    await for (final entry in steamDetailsDir().list())
      if (entry is File) (file: entry, at: (await entry.stat()).modified),
  ];
  if (files.length <= _maxCachedDetails) return;
  files.sort((a, b) => a.at.compareTo(b.at));
  for (final old in files.take(files.length - _maxCachedDetails)) {
    await old.file.delete();
  }
}
