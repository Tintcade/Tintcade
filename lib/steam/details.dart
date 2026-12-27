part of '../steam.dart';

SteamDetails parseStoreDetails(int appid, String body) {
  dynamic root;
  try {
    root = _decodeJson(body);
  } catch (_) {
    throw PlatformExceptionText('Steam sent an unexpected store reply.');
  }
  final rootMap = _asMap(root);
  final entry = rootMap[appid.toString()];
  if (entry == null) {
    throw PlatformExceptionText('Steam has no store details for this game.');
  }
  final entryMap = _asMap(entry);
  if (entryMap['success'] != true) {
    throw PlatformExceptionText('Steam has no store details for this game.');
  }
  final dataRaw = entryMap['data'];
  if (dataRaw == null) {
    throw PlatformExceptionText('Steam has no store details for this game.');
  }
  final data = _asMap(dataRaw);
  final description = data['short_description'] is String
      ? cleanDescription(data['short_description'] as String)
      : '';
  final genres = <String>[];
  final rawGenres = _asList(data['genres']);
  if (rawGenres != null) {
    for (final genre in rawGenres) {
      final desc = _asMap(genre)['description'];
      if (desc is String) {
        final cleaned = cleanDescription(desc);
        if (cleaned.isNotEmpty) genres.add(cleaned);
      }
    }
  }
  final achievementsMap = _asMap(data['achievements']);
  final total = _asInt(achievementsMap['total']);
  final achievementTotal = (total != null && total > 0) ? total : null;
  final hero = heroUrl(appid);
  final assetsRaw = data['library_assets_full'];
  final logo = (assetsRaw != null ? extractLibraryLogo(appid, assetsRaw) : null) ??
      '$steamFastly/$appid/logo.png';
  return SteamDetails(
    description: description,
    genres: genres,
    background: hero,
    logo: logo,
    achievementTotal: achievementTotal,
    achievements: null,
  );
}

Future<SteamDetails> fetchStoreDetails(int appid) async {
  final url = 'https://store.steampowered.com/api/appdetails?appids=$appid&l=english';
  var attempt = 0;
  while (true) {
    attempt += 1;
    try {
      final (status, body) = await _httpGetWithStatus(url);
      if (status == 429 && attempt < 3) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      if (status < 200 || status >= 300) {
        throw PlatformExceptionText(
          'Steam could not load game details (error $status).',
        );
      }
      return parseStoreDetails(appid, body);
    } on PlatformExceptionText {
      rethrow;
    } catch (_) {
      throw PlatformExceptionText(
        'Could not reach Steam. Check your internet connection.',
      );
    }
  }
}

