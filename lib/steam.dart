import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'achievements.dart';
import 'paths.dart';
import 'platform.dart' show PlatformExceptionText, steamLoginCookie;

const steamAchievementIcons =
    'https://shared.akamai.steamstatic.com/community_assets/images/apps';
const steamCdn =
    'https://shared.akamai.steamstatic.com/store_item_assets/steam/apps';
const steamFastly =
    'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps';
const steamIcons =
    'https://media.steampowered.com/steamcommunity/public/images/apps';
const steamcmdApi = 'https://api.steamcmd.net/v1/info';
const cacheVersion = 2;
const detailsMaxAge = Duration(hours: 24);

class SteamAccount {
  const SteamAccount({required this.id, required this.name, required this.avatar});
  final String id;
  final String name;
  final String avatar;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'avatar': avatar};
}

class SteamGame {
  SteamGame({
    required this.appid,
    required this.name,
    required this.playtimeMinutes,
    required this.cover,
    required this.wide,
    this.icon,
    this.lastPlayedAt,
  });

  final int appid;
  String name;
  int playtimeMinutes;
  final String cover;
  final String wide;
  String? icon;
  int? lastPlayedAt;

  Map<String, dynamic> toJson() => {
        'appid': appid,
        'name': name,
        'playtimeMinutes': playtimeMinutes,
        'cover': cover,
        'wide': wide,
        'icon': icon,
        'lastPlayedAt': lastPlayedAt,
      };

  factory SteamGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return SteamGame(
      appid: _asInt(map['appid']) ?? 0,
      name: map['name'] is String ? map['name'] as String : '',
      playtimeMinutes: _asInt(map['playtimeMinutes']) ?? 0,
      cover: map['cover'] is String ? map['cover'] as String : '',
      wide: map['wide'] is String ? map['wide'] as String : '',
      icon: map['icon'] is String ? map['icon'] as String : null,
      lastPlayedAt: _asInt(map['lastPlayedAt']),
    );
  }
}

class SteamDetails {
  SteamDetails({
    required this.description,
    required this.genres,
    this.background,
    this.logo,
    this.achievementTotal,
    this.achievements,
    this.achievementItems,
  });

  String description;
  List<String> genres;
  String? background;
  String? logo;
  int? achievementTotal;
  List<int>? achievements;
  List<GameAchievement>? achievementItems;

  Map<String, dynamic> toJson() => {
        'description': description,
        'genres': genres,
        'background': background,
        'logo': logo,
        'achievementTotal': achievementTotal,
        'achievements': achievements,
        'achievementItems': achievementItems == null
            ? null
            : [for (final item in achievementItems!) item.toJson()],
      };

  factory SteamDetails.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final genres = <String>[];
    if (map['genres'] is List) {
      for (final g in map['genres'] as List) {
        if (g is String) genres.add(g);
      }
    }
    List<int>? achievements;
    if (map['achievements'] is List && (map['achievements'] as List).length >= 2) {
      final list = map['achievements'] as List;
      achievements = [_asInt(list[0]) ?? 0, _asInt(list[1]) ?? 0];
    }
    List<GameAchievement>? achievementItems;
    if (map['achievementItems'] is List) {
      achievementItems = [
        for (final item in map['achievementItems'] as List)
          GameAchievement.fromJson(item),
      ];
    }
    return SteamDetails(
      description: map['description'] is String ? map['description'] as String : '',
      genres: genres,
      background: map['background'] is String ? map['background'] as String : null,
      logo: map['logo'] is String ? map['logo'] as String : null,
      achievementTotal: _asInt(map['achievementTotal']),
      achievements: achievements,
      achievementItems: achievementItems,
    );
  }
}

class _SteamSession {
  _SteamSession({
    this.id = '',
    this.name = '',
    this.avatar = '',
    this.accessToken = '',
    this.webCookie = '',
  });

  String id;
  String name;
  String avatar;
  String accessToken;
  String webCookie;

  SteamAccount account() => SteamAccount(id: id, name: name, avatar: avatar);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'avatar': avatar,
        'accessToken': accessToken,
        'webCookie': webCookie,
      };

  factory _SteamSession.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return _SteamSession(
      id: map['id'] is String ? map['id'] as String : '',
      name: map['name'] is String ? map['name'] as String : '',
      avatar: map['avatar'] is String ? map['avatar'] as String : '',
      accessToken: map['accessToken'] is String ? map['accessToken'] as String : '',
      webCookie: map['webCookie'] is String ? map['webCookie'] as String : '',
    );
  }
}

class _CachedDetails {
  _CachedDetails({required this.fetchedAt, required this.details});
  int fetchedAt;
  SteamDetails details;

  Map<String, dynamic> toJson() => {
        'fetchedAt': fetchedAt,
        'details': details.toJson(),
      };
}

class _SteamCache {
  _SteamCache({
    this.version = cacheVersion,
    this.accountId = '',
    List<SteamGame>? games,
    Map<String, _CachedDetails>? details,
  })  : games = games ?? [],
        details = details ?? {};

  int version;
  String accountId;
  List<SteamGame> games;
  Map<String, _CachedDetails> details;

  Map<String, dynamic> toJson() => {
        'version': version,
        'accountId': accountId,
        'games': [for (final g in games) g.toJson()],
        'details': {
          for (final entry in details.entries) entry.key: entry.value.toJson(),
        },
      };

  factory _SteamCache.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final games = <SteamGame>[];
    if (map['games'] is List) {
      for (final g in map['games'] as List) {
        games.add(SteamGame.fromJson(g));
      }
    }
    final details = <String, _CachedDetails>{};
    if (map['details'] is Map) {
      for (final entry in (map['details'] as Map).entries) {
        final value = entry.value is Map
            ? Map<String, dynamic>.from(entry.value as Map)
            : <String, dynamic>{};
        details[entry.key.toString()] = _CachedDetails(
          fetchedAt: _asInt(value['fetchedAt']) ?? 0,
          details: SteamDetails.fromJson(value['details']),
        );
      }
    }
    return _SteamCache(
      version: _asInt(map['version']) ?? 0,
      accountId: map['accountId'] is String ? map['accountId'] as String : '',
      games: games,
      details: details,
    );
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is bool) return value ? 1 : 0;
  if (value is String) return int.tryParse(value.trim());
  return null;
}

dynamic _decodeJson(String body) => jsonDecode(body);

Map<String, dynamic> _asMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<dynamic>? _asList(dynamic value) => value is List ? value : null;

String percentEncode(String value) {
  final out = StringBuffer();
  for (final byte in utf8.encode(value)) {
    final c = String.fromCharCode(byte);
    if (RegExp(r'[A-Za-z0-9\-._~]').hasMatch(c)) {
      out.write(c);
    } else {
      out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

String percentDecode(String value) {
  final bytes = utf8.encode(value);
  final out = <int>[];
  var i = 0;
  while (i < bytes.length) {
    final b = bytes[i];
    if (b == 0x2b) {
      out.add(0x20);
    } else if (b == 0x25 && i + 2 < bytes.length) {
      final hex = String.fromCharCodes(bytes.sublist(i + 1, i + 3));
      final parsed = int.tryParse(hex, radix: 16);
      if (parsed != null) {
        out.add(parsed);
        i += 2;
      } else {
        out.add(b);
      }
    } else {
      out.add(b);
    }
    i++;
  }
  return utf8.decode(out, allowMalformed: true);
}

(String, String)? steamCredentials(String cookie) {
  final decoded = percentDecode(cookie);
  final index = decoded.indexOf('||');
  if (index < 0) return null;
  final id = decoded.substring(0, index);
  final token = decoded.substring(index + 2).trim();
  final validId =
      id.length == 17 && RegExp(r'^\d{17}$').hasMatch(id);
  if (!validId || token.isEmpty) return null;
  return (id, token);
}

String fallbackName(String id) {
  final tail = id.length <= 4 ? id : id.substring(id.length - 4);
  return 'Steam user $tail';
}

String xmlUnescape(String value) {
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

String? tagValue(String xml, String tag) {
  final open = '<$tag>';
  final close = '</$tag>';
  final start = xml.indexOf(open);
  if (start < 0) return null;
  final contentStart = start + open.length;
  final end = xml.indexOf(close, contentStart);
  if (end < 0) return null;
  var text = xml.substring(contentStart, end);
  if (text.startsWith('<![CDATA[') && text.endsWith(']]>')) {
    text = text.substring(9, text.length - 3);
  }
  return xmlUnescape(text.trim());
}

String cleanDescription(String text) {
  final stripped = StringBuffer();
  var inTag = false;
  for (final c in text.split('')) {
    if (c == '<') {
      inTag = true;
    } else if (c == '>') {
      inTag = false;
    } else if (!inTag) {
      stripped.write(c);
    }
  }
  return xmlUnescape(stripped.toString())
      .replaceAll('\u00a0', ' ')
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .join(' ');
}

String coverUrl(int appid) => '$steamCdn/$appid/library_600x900.jpg';
String wideUrl(int appid) => '$steamCdn/$appid/header.jpg';
String heroUrl(int appid) => '$steamCdn/$appid/library_hero.jpg';

String steamTitleKey(String title) => title.toLowerCase()
    .replaceAll(RegExp(r'[™®©]'), '')
    .replaceAll(RegExp(r"['’]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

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

int? valueU32(dynamic value) {
  final n = _asInt(value);
  if (n == null || n < 0) return null;
  return n;
}

String? valueText(dynamic value) {
  if (value is String) return value;
  if (value is num) return value.toString();
  return null;
}

String ownedGamesUrl(String token, String id) =>
    'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?format=json&access_token=${percentEncode(token)}&steamid=${percentEncode(id)}&include_appinfo=true&include_played_free_games=true&include_free_sub=true&language=english';

String familyGroupUrl(String token, String id) =>
    'https://api.steampowered.com/IFamilyGroupsService/GetFamilyGroupForUser/v1/?access_token=${percentEncode(token)}&steamid=${percentEncode(id)}';

String familyLibraryUrl(String token, String id, String group) =>
    'https://api.steampowered.com/IFamilyGroupsService/GetSharedLibraryApps/v1/?access_token=${percentEncode(token)}&steamid=${percentEncode(id)}&family_groupid=${percentEncode(group)}&include_own=true&include_excluded=true&include_free=true&language=english';

String clientAppListUrl(String token) =>
    'https://api.steampowered.com/IClientCommService/GetClientAppList/v1/?fields=games&access_token=${percentEncode(token)}&language=english';

String? parseFamilyGroup(String body) {
  final root = _asMap(_decodeJson(body));
  final response = root['response'];
  if (response is! Map) return null;
  if (response['is_not_member_of_any_group'] == true) return null;
  final id = valueText(response['family_groupid'])?.trim();
  if (id == null || id.isEmpty) return null;
  return id;
}

List<SteamGame> parseFamilyGames(String body, String selfId) {
  dynamic root;
  try {
    root = _decodeJson(body);
  } catch (_) {
    throw PlatformExceptionText('Steam sent an unexpected family reply.');
  }
  final apps =
      _asList(_asMap(root)['response'] is Map ? _asMap(_asMap(root)['response'])['apps'] : null);
  if (apps == null) return [];
  final games = <SteamGame>[];
  for (final item in apps) {
    final app = _asMap(item);
    final appid = valueU32(app['appid']);
    if (appid == null) continue;
    final name = app['name'] is String ? (app['name'] as String).trim() : '';
    if (name.isEmpty) continue;
    final owners = _asList(app['owner_steamids']);
    final ownedByMe = owners != null &&
        owners.any((owner) => valueText(owner) == selfId);
    final excludeReason = valueU32(app['exclude_reason']) ?? 0;
    if (excludeReason != 0 && !ownedByMe) continue;
    final iconHash = app['img_icon_hash'] is String
        ? app['img_icon_hash'] as String
        : (app['img_icon_url'] is String ? app['img_icon_url'] as String : null);
    final lastPlayedRaw = _asInt(app['rt_last_played']);
    final lastPlayed = (lastPlayedRaw != null && lastPlayedRaw > 0)
        ? lastPlayedRaw
        : null;
    games.add(SteamGame(
      appid: appid,
      name: name,
      playtimeMinutes: valueU32(app['rt_playtime']) ?? 0,
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      icon: iconHash == null ? null : iconFromHash(appid, iconHash),
      lastPlayedAt: lastPlayed,
    ));
  }
  return games;
}

List<SteamGame> parseClientAppList(String body) {
  dynamic root;
  try {
    root = _decodeJson(body);
  } catch (_) {
    return [];
  }
  final response = _asMap(_asMap(root)['response']);
  final apps = _asList(response['apps']);
  if (apps == null) return [];
  final games = <SteamGame>[];
  for (final item in apps) {
    final app = _asMap(item);
    final appid = valueU32(app['appid']);
    if (appid == null) continue;
    final rawName = app['app'] ?? app['name'];
    if (rawName is! String) continue;
    final name = rawName.trim();
    if (name.isEmpty) continue;
    games.add(SteamGame(
      appid: appid,
      name: name,
      playtimeMinutes: 0,
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      icon: null,
      lastPlayedAt: null,
    ));
  }
  return games;
}

List<SteamGame> mergeSteamGames(List<SteamGame> games, List<SteamGame> extra) {
  final index = <int, int>{};
  for (var i = 0; i < games.length; i++) {
    index[games[i].appid] = i;
  }
  for (final game in extra) {
    final i = index[game.appid];
    if (i != null) {
      final existing = games[i];
      if (existing.name.trim().isEmpty) existing.name = game.name;
      if (existing.playtimeMinutes == 0) {
        existing.playtimeMinutes = game.playtimeMinutes;
      }
      existing.icon ??= game.icon;
      existing.lastPlayedAt ??= game.lastPlayedAt;
    } else {
      index[game.appid] = games.length;
      games.add(game);
    }
  }
  games.removeWhere((game) => game.name.trim().isEmpty);
  final order = <SteamGame, int>{};
  for (var i = 0; i < games.length; i++) {
    order[games[i]] = i;
  }
  games.sort((a, b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) return byName;
    return order[a]!.compareTo(order[b]!);
  });
  return games;
}

List<SteamGame> parseOwnedGames(String body) {
  dynamic root;
  try {
    root = _decodeJson(body);
  } catch (_) {
    throw PlatformExceptionText('Steam sent an unexpected reply.');
  }
  final response = _asMap(_asMap(root)['response']);
  final rawGames = _asList(response['games']);
  if (rawGames == null) {
    if (_asInt(response['game_count']) == 0) return [];
    throw PlatformExceptionText(
      'Steam did not return your game list. Log out and log in to Steam again.',
    );
  }
  final out = <SteamGame>[];
  for (final item in rawGames) {
    final game = _asMap(item);
    final appid = valueU32(game['appid']);
    if (appid == null) continue;
    final rawName = game['name'];
    if (rawName is! String) continue;
    final name = rawName.trim();
    if (name.isEmpty) continue;
    final iconHash =
        game['img_icon_url'] is String ? game['img_icon_url'] as String : null;
    final lastPlayedRaw = _asInt(game['rtime_last_played']);
    out.add(SteamGame(
      appid: appid,
      name: name,
      playtimeMinutes: valueU32(game['playtime_forever']) ?? 0,
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      icon: iconHash == null ? null : iconFromHash(appid, iconHash),
      lastPlayedAt:
          (lastPlayedRaw != null && lastPlayedRaw > 0) ? lastPlayedRaw : null,
    ));
  }
  final order = <SteamGame, int>{};
  for (var i = 0; i < out.length; i++) {
    order[out[i]] = i;
  }
  out.sort((a, b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) return byName;
    return order[a]!.compareTo(order[b]!);
  });
  return out;
}

Future<String> _httpGet(
  String url, {
  Duration timeout = const Duration(seconds: 15),
  Map<String, String>? headers,
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
    request.headers.set('User-Agent', 'Tintcade/0.1');
    headers?.forEach(request.headers.set);
    final response = await request.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
    }
    final body = utf8.decode(builder.takeBytes(), allowMalformed: true);
    return body;
  } finally {
    client.close(force: true);
  }
}

Future<(int, String)> _httpGetWithStatus(
  String url, {
  Duration timeout = const Duration(seconds: 15),
  Map<String, String>? headers,
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
    request.headers.set('User-Agent', 'Tintcade/0.1');
    headers?.forEach(request.headers.set);
    final response = await request.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
    }
    final body = utf8.decode(builder.takeBytes(), allowMalformed: true);
    return (response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

Future<String> steamApiGet(String url) async {
  var attempt = 0;
  while (true) {
    attempt += 1;
    try {
      final (status, body) = await _httpGetWithStatus(url);
      if (status == 429 && attempt < 3) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      if (status == 401 || status == 403) {
        throw PlatformExceptionText(
          'Steam login expired. Log out and log in to Steam again.',
        );
      }
      if (status < 200 || status >= 300) {
        throw PlatformExceptionText(
          'Steam could not load your games (error $status).',
        );
      }
      return body;
    } on PlatformExceptionText {
      rethrow;
    } catch (_) {
      throw PlatformExceptionText(
        'Could not reach Steam. Check your internet connection.',
      );
    }
  }
}

Future<List<SteamGame>> fetchOwnedGames(String token, String id) async {
  final body = await steamApiGet(ownedGamesUrl(token, id));
  return parseOwnedGames(body);
}

Future<List<SteamGame>?> fetchFamilyGames(String token, String id) async {
  try {
    final groupBody = await steamApiGet(familyGroupUrl(token, id));
    final group = parseFamilyGroup(groupBody);
    if (group == null) return null;
    final body = await steamApiGet(familyLibraryUrl(token, id, group));
    return parseFamilyGames(body, id);
  } catch (_) {
    return null;
  }
}

Future<List<SteamGame>?> fetchClientApps(String token) async {
  try {
    final body = await steamApiGet(clientAppListUrl(token));
    return parseClientAppList(body);
  } catch (_) {
    return null;
  }
}

String? storeItemLogoUrl(int appid, String filename) {
  final name = filename.trim().replaceFirst(RegExp(r'^/+'), '');
  if (name.isEmpty ||
      name.contains('..') ||
      name.contains('://') ||
      name.contains('?') ||
      name.contains('#') ||
      !name.endsWith('.png')) {
    return null;
  }
  return '$steamFastly/$appid/$name';
}

String? extractLibraryLogo(int appid, dynamic libraryAssets) {
  final logo = _asMap(libraryAssets)['library_logo'];
  if (logo is! Map) return null;
  final logoMap = Map<String, dynamic>.from(logo);
  for (final key in ['image', 'image2x']) {
    final rawEntries = logoMap[key];
    if (rawEntries is! Map) continue;
    final entries = Map<String, dynamic>.from(rawEntries);
    for (final lang in ['english', 'en']) {
      final name = entries[lang];
      if (name is String) {
        final url = storeItemLogoUrl(appid, name);
        if (url != null) return url;
      }
    }
    for (final value in entries.values) {
      if (value is String) {
        final url = storeItemLogoUrl(appid, value);
        if (url != null) return url;
      }
    }
  }
  return null;
}

String? parseSteamcmdLogo(int appid, String body) {
  dynamic root;
  try {
    root = _decodeJson(body);
  } catch (_) {
    return null;
  }
  final app = _asMap(_asMap(_asMap(root)['data'])[appid.toString()]);
  final libraryAssets = _asMap(_asMap(app['common'])['library_assets_full']);
  if (libraryAssets.isEmpty) return null;
  return extractLibraryLogo(appid, libraryAssets);
}

Future<String?> fetchSteamcmdLogo(int appid) async {
  try {
    final body = await _httpGet(
      '$steamcmdApi/$appid',
      timeout: const Duration(seconds: 5),
    );
    return parseSteamcmdLogo(appid, body);
  } catch (_) {
    return null;
  }
}

bool isSteamAssetHash(String name) =>
    name.length == 40 && RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(name);

String? localLibraryLogoIn(String root, int appid) {
  try {
    final cache = Directory('$root/appcache/librarycache/$appid');
    if (!cache.existsSync()) return null;
    DateTime? best;
    String? bestUrl;
    for (final entry in cache.listSync(followLinks: false)) {
      if (entry is! Directory) continue;
      final hash = entry.path.split(Platform.pathSeparator).last;
      if (!isSteamAssetHash(hash)) continue;
      final logo = File('${entry.path}/logo.png');
      if (!logo.existsSync()) continue;
      final modified = logo.statSync().modified;
      if (best == null || modified.isAfter(best)) {
        best = modified;
        bestUrl = '$steamFastly/$appid/$hash/logo.png';
      }
    }
    return bestUrl;
  } catch (_) {
    return null;
  }
}

List<String> steamInstallRoots() {
  final roots = <String>[];
  final env = Platform.environment;
  final home = env['HOME'];
  if (home != null) {
    roots.addAll([
      '$home/.steam/steam',
      '$home/.steam/root',
      '$home/.local/share/Steam',
      '$home/.var/app/com.valvesoftware.Steam/.local/share/Steam',
      '$home/Library/Application Support/Steam',
    ]);
  }
  final steamDir = env['STEAM_DIR'];
  if (steamDir != null) roots.add(steamDir);
  if (Platform.isWindows) {
    for (final variable in ['ProgramFiles(x86)', 'ProgramFiles']) {
      final dir = env[variable];
      if (dir != null) roots.add('$dir\\Steam');
    }
  }
  roots.removeWhere((root) => !Directory(root).existsSync());
  return roots;
}

String? localLibraryLogo(int appid) {
  for (final root in steamInstallRoots()) {
    final logo = localLibraryLogoIn(root, appid);
    if (logo != null) return logo;
  }
  return null;
}

bool isPlainLogo(int appid, String logo) =>
    logo == '$steamFastly/$appid/logo.png' || logo == '$steamCdn/$appid/logo.png';

class InstalledSteamGame {
  const InstalledSteamGame({
    required this.appid,
    required this.name,
    required this.installPath,
    this.sizeBytes,
  });

  final int appid;
  final String name;
  final String installPath;
  final int? sizeBytes;

  Map<String, dynamic> toJson() => {
        'appid': appid,
        'name': name,
        'installPath': installPath,
        'sizeBytes': sizeBytes,
      };

  factory InstalledSteamGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return InstalledSteamGame(
      appid: _asInt(map['appid']) ?? 0,
      name: map['name'] is String ? map['name'] as String : '',
      installPath: map['installPath'] is String ? map['installPath'] as String : '',
      sizeBytes: _asInt(map['sizeBytes']),
    );
  }
}

String _vdfText(String value) => value
    .replaceAll(r'\\', '\\')
    .replaceAll(r'\"', '"')
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\t', '\t');

List<String> parseSteamLibraryFolders(String text) {
  final out = <String>[];
  final pattern = RegExp(r'"path"\s+"([^"]*)"', caseSensitive: false);
  for (final match in pattern.allMatches(text)) {
    final path = _vdfText(match.group(1) ?? '').trim();
    if (path.isNotEmpty && !out.contains(path)) out.add(path);
  }
  return out;
}

Map<String, String> parseSteamManifest(String text) {
  final out = <String, String>{};
  final pattern = RegExp(r'^\s*"([^"]+)"\s+"([^"]*)"', multiLine: true);
  for (final match in pattern.allMatches(text)) {
    final key = match.group(1) ?? '';
    final value = _vdfText(match.group(2) ?? '');
    if (key.isNotEmpty) out.putIfAbsent(key, () => value);
  }
  return out;
}

bool _steamToolName(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('steam linux runtime') ||
      lower.startsWith('proton ') ||
      lower == 'steamworks common redistributables' ||
      lower == 'steamvr';
}

List<String> steamLibraryRoots({List<String>? installRoots}) {
  final roots = <String>[];
  final seen = <String>{};
  void add(String root) {
    if (root.isEmpty) return;
    var resolved = root;
    try {
      resolved = Directory(root).resolveSymbolicLinksSync();
    } catch (_) {}
    if (!Directory(resolved).existsSync()) return;
    if (seen.add(resolved)) roots.add(resolved);
  }

  for (final root in installRoots ?? steamInstallRoots()) {
    add(root);
    for (final folder in ['steamapps/libraryfolders.vdf', 'config/libraryfolders.vdf']) {
      try {
        final file = File('$root/$folder');
        if (!file.existsSync()) continue;
        for (final path in parseSteamLibraryFolders(file.readAsStringSync())) {
          add(path);
        }
      } catch (_) {}
    }
  }
  return roots;
}

List<InstalledSteamGame> scanInstalledSteamGames({List<String>? libraryRoots}) {
  final games = <int, InstalledSteamGame>{};
  for (final root in libraryRoots ?? steamLibraryRoots()) {
    for (final folder in ['steamapps', 'SteamApps']) {
      final steamapps = Directory('$root/$folder');
      if (!steamapps.existsSync()) continue;
      List<FileSystemEntity> entries;
      try {
        entries = steamapps.listSync(followLinks: false);
      } catch (_) {
        continue;
      }
      for (final entry in entries) {
        if (entry is! File) continue;
        final base = entry.path.split(Platform.pathSeparator).last;
        if (!base.startsWith('appmanifest_') || !base.endsWith('.acf')) {
          continue;
        }
        try {
          final data = parseSteamManifest(entry.readAsStringSync());
          final appid = int.tryParse(data['appid'] ?? '') ??
              int.tryParse(base.substring(12, base.length - 4));
          final name = (data['name'] ?? '').trim();
          final installDir = (data['installdir'] ?? '').trim();
          if (appid == null || appid <= 0 || name.isEmpty) continue;
          if (installDir.isEmpty || _steamToolName(name)) continue;
          final installPath = '${steamapps.path}/common/$installDir';
          if (!Directory(installPath).existsSync()) continue;
          final size = int.tryParse(data['SizeOnDisk'] ?? '');
          games.putIfAbsent(
            appid,
            () => InstalledSteamGame(
              appid: appid,
              name: name,
              installPath: installPath,
              sizeBytes: size != null && size > 0 ? size : null,
            ),
          );
        } catch (_) {}
      }
    }
  }
  final list = games.values.toList();
  list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return list;
}

Future<void> _writeInstalledSteam(List<InstalledSteamGame> games) async {
  final file = steamInstalledFile();
  try {
    await file.parent.create(recursive: true);
    final json = const JsonEncoder.withIndent('  ').convert({
      'games': [for (final game in games) game.toJson()],
    });
    final temp = File('${file.path}.tmp');
    await temp.writeAsString('$json\n');
    await temp.rename(file.path);
  } catch (_) {}
}

Future<List<InstalledSteamGame>> _readInstalledSteam() async {
  try {
    final file = steamInstalledFile();
    if (!await file.exists()) return [];
    final raw = jsonDecode(await file.readAsString());
    final list = raw is Map ? raw['games'] : raw;
    if (list is! List) return [];
    return [for (final item in list) InstalledSteamGame.fromJson(item)]
        .where((game) => game.appid > 0 && game.installPath.isNotEmpty)
        .toList();
  } catch (_) {
    return [];
  }
}

Future<List<InstalledSteamGame>> installedSteamGames({
  bool refresh = false,
  List<String>? libraryRoots,
}) async {
  final file = steamInstalledFile();
  if (!refresh && await file.exists()) return _readInstalledSteam();
  final games = scanInstalledSteamGames(libraryRoots: libraryRoots);
  await _writeInstalledSteam(games);
  return games;
}

Future<List<InstalledSteamGame>> importInstalledSteamGames({
  List<String>? libraryRoots,
  bool write = true,
}) async {
  final games = scanInstalledSteamGames(libraryRoots: libraryRoots);
  if (write) await _writeInstalledSteam(games);
  return games;
}

String steamLaunchUri(int appid) => 'steam://launch/$appid';

Future<void> launchSteamGame(int appid) async {
  final uri = steamLaunchUri(appid);
  if (Platform.isLinux) {
    try {
      final opened = await Process.run('xdg-open', [uri]);
      if (opened.exitCode == 0) return;
    } catch (_) {}
    try {
      final opened = await Process.run('steam', [uri]);
      if (opened.exitCode == 0) return;
    } catch (_) {}
    throw PlatformExceptionText('Could not open the game in Steam.');
  }
  final opener = Platform.isWindows ? 'rundll32.exe' : 'open';
  final result = await Process.run(opener, [
    if (Platform.isWindows) 'url.dll,FileProtocolHandler',
    uri,
  ]);
  if (result.exitCode != 0) {
    throw PlatformExceptionText('Could not open the game in Steam.');
  }
}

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

class SteamAchievementData {
  const SteamAchievementData({
    this.unlocked,
    this.total,
    this.items = const [],
  });

  final int? unlocked;
  final int? total;
  final List<GameAchievement> items;
}

String? _achievementDate(dynamic value) {
  final seconds = _asInt(value);
  if (seconds == null || seconds <= 0) return null;
  final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

SteamAchievementData? parseSteamAchievements(int appid, String html) {
  const marker = 'id="valve-ssr-data"';
  final start = html.indexOf(marker);
  if (start < 0) return null;
  final gt = html.indexOf('>', start);
  if (gt < 0) return null;
  final jsonStart = gt + 1;
  final jsonEndRel = html.indexOf('</script>', jsonStart);
  if (jsonEndRel < 0) return null;
  dynamic root;
  try {
    root = jsonDecode(html.substring(jsonStart, jsonEndRel).trim());
  } catch (_) {
    return null;
  }
  final rootMap = _asMap(root);
  final renderContext = _asMap(rootMap['renderContext']);
  final queryDataRaw = renderContext['queryData'];
  if (queryDataRaw is! String) return null;
  dynamic queryData;
  try {
    queryData = jsonDecode(queryDataRaw);
  } catch (_) {
    return null;
  }
  final queries = _asList(_asMap(queryData)['queries']);
  if (queries == null) return null;
  final schema = <String, Map<String, dynamic>>{};
  final schemaOrder = <String>[];
  final unlockedByKey = <String, ({bool unlocked, int? time})>{};
  var hasUserData = false;
  for (final query in queries) {
    final queryMap = _asMap(query);
    final key = _asList(queryMap['queryKey']);
    if (key == null ||
        key.length < 3 ||
        key[0] != 'achievements') {
      continue;
    }
    final state = _asMap(queryMap['state']);
    final data = _asMap(state['data']);
    final kind = key[2];
    if (kind == 'schema_v2') {
      final groups = _asList(data['groups']);
      if (groups == null) continue;
      for (final rawGroup in groups) {
        final items = _asList(_asMap(rawGroup)['achievements']);
        if (items == null) continue;
        for (final rawItem in items) {
          final item = Map<String, dynamic>.from(_asMap(rawItem));
          final internalKey = valueText(item['internal_key']);
          final apiName = valueText(item['api_name']);
          final id = internalKey ?? apiName;
          if (id == null || id.isEmpty) continue;
          schema[id] = item;
          schemaOrder.add(id);
        }
      }
    } else if (kind == 'user_achievements') {
      if (!data.containsKey('achievements')) continue;
      hasUserData = true;
      final raw = data['achievements'];
      if (raw is Map) {
        for (final entry in raw.entries) {
          final keyName = entry.key.toString();
          final value = entry.value;
          if (value is Map) {
            final fields = Map<String, dynamic>.from(value);
            final unlocked = fields['unlocked'] == true ||
                fields['achieved'] == true;
            final internalKey =
                valueText(fields['internal_key']) ??
                valueText(fields['api_name']) ??
                keyName;
            unlockedByKey[internalKey] = (
              unlocked: unlocked,
              time: _asInt(fields['unlock_time']) ??
                  _asInt(fields['unlocktime']),
            );
          } else if (value == true || (value is num && value > 0)) {
            unlockedByKey[keyName] = (unlocked: true, time: null);
          }
        }
      } else if (raw is List) {
        for (final value in raw) {
          if (value is! Map) continue;
          final fields = Map<String, dynamic>.from(value);
          final unlocked = fields['unlocked'] == true ||
              fields['achieved'] == true ||
              ((_asInt(fields['unlocktime']) ?? 0) > 0);
          final id = valueText(fields['internal_key']) ??
              valueText(fields['api_name']) ??
              valueText(fields['name']);
          if (id != null) {
            unlockedByKey[id] = (
              unlocked: unlocked,
              time: _asInt(fields['unlock_time']) ??
                  _asInt(fields['unlocktime']),
            );
          }
        }
      }
    }
  }
  if (!hasUserData || schema.isEmpty) return null;
  final items = <GameAchievement>[];
  var count = 0;
  for (final id in schemaOrder) {
    final item = schema[id]!;
    final internalKey = valueText(item['internal_key']) ?? id;
    final apiName = valueText(item['api_name']) ?? internalKey;
    final user = unlockedByKey[internalKey] ?? unlockedByKey[apiName];
    final unlocked = user?.unlocked ?? false;
    if (unlocked) count++;
    final hidden = item['hidden'] == true;
    final title = valueText(item['name']) ??
        valueText(item['display_name']) ??
        'Achievement';
    var description = cleanDescription(valueText(item['description']) ?? '');
    if (hidden && !unlocked && description.isEmpty) {
      description = 'Hidden achievement';
    }
    final iconFile = unlocked
        ? valueText(item['icon_achieved'])
        : valueText(item['icon_unachieved']);
    items.add(GameAchievement(
      id: apiName,
      title: title,
      description: description,
      icon: iconFile == null || iconFile.isEmpty
          ? null
          : '$steamAchievementIcons/$appid/$iconFile',
      unlocked: unlocked,
      unlockedAt: _achievementDate(user?.time),
      hidden: hidden,
      store: 'Steam',
    ));
  }
  final unlocked = hasUserData ? count : null;
  return SteamAchievementData(
    unlocked: unlocked,
    total: items.length,
    items: items,
  );
}

int? parseUnlockedAchievements(String html) {
  return parseSteamAchievements(0, html)?.unlocked;
}

Future<SteamAchievementData?> fetchSteamAchievements(
  int appid,
  String id,
  String cookie,
) async {
  if (id.isEmpty || cookie.isEmpty) return null;
  try {
    final body = await _httpGet(
      'https://steamcommunity.com/profiles/$id/achievements/$appid?l=english',
      timeout: const Duration(seconds: 10),
      headers: {'Cookie': 'steamLoginSecure=$cookie'},
    );
    return parseSteamAchievements(appid, body);
  } catch (_) {
    return null;
  }
}

Future<(String, String)?> fetchProfileXml(String id, String cookie) async {
  try {
    final xml = await _httpGet(
      'https://steamcommunity.com/profiles/$id/?xml=1',
      timeout: const Duration(seconds: 8),
      headers: {'Cookie': 'steamLoginSecure=$cookie'},
    );
    final name = tagValue(xml, 'steamID');
    if (name == null || name.isEmpty) return null;
    final avatar = tagValue(xml, 'avatarFull') ?? '';
    return (name, avatar);
  } catch (_) {
    return null;
  }
}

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

Future<_SteamSession?> _readSession(File path) async {
  try {
    final text = await path.readAsString();
    return _SteamSession.fromJson(jsonDecode(text));
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 2) return null;
    throw PlatformExceptionText('Could not open steam.json: ${e.message}');
  } catch (e) {
    throw PlatformExceptionText('Could not read steam.json: $e');
  }
}

Future<void> _writeSession(File path, _SteamSession session) async {
  await path.parent.create(recursive: true);
  final json = const JsonEncoder.withIndent('  ').convert(session.toJson());
  await path.writeAsString('$json\n');
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', path.path]);
    } catch (_) {}
  }
}

Future<List<_SteamSession>> _readAccounts(File path) async {
  try {
    final raw = jsonDecode(await path.readAsString());
    final list = _asList(_asMap(raw)['accounts']) ?? const [];
    final accounts = <_SteamSession>[];
    for (final item in list) {
      final session = _SteamSession.fromJson(item);
      if (session.id.isNotEmpty && session.accessToken.isNotEmpty) {
        accounts.add(session);
      }
    }
    return accounts;
  } catch (_) {
    return [];
  }
}

Future<void> _writeAccounts(File path, List<_SteamSession> accounts) async {
  try {
    await path.parent.create(recursive: true);
    final json = const JsonEncoder.withIndent('  ').convert({
      'accounts': [for (final account in accounts) account.toJson()],
    });
    final temp = File('${path.path}.tmp');
    await temp.writeAsString('$json\n');
    await temp.rename(path.path);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', path.path]);
      } catch (_) {}
    }
  } catch (_) {}
}

Future<void> _rememberAccount(_SteamSession session, {Directory? dir}) async {
  if (session.id.isEmpty || session.accessToken.isEmpty) return;
  final path = steamAccountsFile(dir);
  final saved = await _readAccounts(path);
  final next = [
    for (final item in saved)
      if (item.id != session.id) item,
    session,
  ];
  await _writeAccounts(path, next);
}

Future<SteamAccount?> steamAccount() async {
  final path = steamSessionFile();
  var session = await _readSession(path);
  if (session == null) return null;
  if (session.accessToken.isEmpty ||
      session.webCookie.isEmpty ||
      (session.avatar.isNotEmpty &&
          session.name.isNotEmpty &&
          !session.name.startsWith('Steam user'))) {
  } else {
    final profile = await fetchProfileXml(session.id, session.webCookie);
    if (profile != null) {
      session.name = profile.$1;
      session.avatar = profile.$2;
      await _writeSession(path, session);
      await _rememberAccount(session);
    }
  }
  if (session.id.isNotEmpty && session.accessToken.isNotEmpty) {
    return session.account();
  }
  return null;
}

Future<List<SteamAccount>> steamSavedAccounts({Directory? dir}) async {
  final byId = <String, _SteamSession>{};
  for (final session in await _readAccounts(steamAccountsFile(dir))) {
    byId[session.id] = session;
  }
  try {
    final active = await _readSession(steamSessionFile(dir));
    if (active != null &&
        active.id.isNotEmpty &&
        active.accessToken.isNotEmpty) {
      byId[active.id] = active;
    }
  } catch (_) {}
  return [for (final session in byId.values) session.account()];
}

Future<SteamAccount> switchSteamAccount(String accountId, {Directory? dir}) async {
  final saved = await _readAccounts(steamAccountsFile(dir));
  _SteamSession? target;
  for (final session in saved) {
    if (session.id == accountId) {
      target = session;
      break;
    }
  }
  if (target == null) {
    throw PlatformExceptionText('That Steam account is no longer saved.');
  }
  await _writeSession(steamSessionFile(dir), target);
  return target.account();
}

Future<SteamAccount> steamLogin() async {
  final cookie = await steamLoginCookie();
  final creds = steamCredentials(cookie);
  if (creds == null) {
    throw PlatformExceptionText('Steam did not return a login token. Try again.');
  }
  final (id, accessToken) = creds;
  final profile = await fetchProfileXml(id, cookie);
  final name = profile?.$1 ?? fallbackName(id);
  final avatar = profile?.$2 ?? '';
  final session = _SteamSession(
    id: id,
    name: name,
    avatar: avatar,
    accessToken: accessToken,
    webCookie: cookie,
  );
  await _writeSession(steamSessionFile(), session);
  await _rememberAccount(session);
  return session.account();
}

Future<List<SteamGame>> steamGamesCached() async {
  final session = await _readSession(steamSessionFile());
  if (session == null || session.id.isEmpty) return [];
  return _cachedGames(steamCacheFile(), session.id);
}

Future<List<SteamGame>> steamGames() async {
  final session = await _readSession(steamSessionFile());
  if (session == null) {
    throw PlatformExceptionText('Log in to Steam first.');
  }
  if (session.id.isEmpty || session.accessToken.isEmpty) {
    throw PlatformExceptionText('Log in to Steam first.');
  }
  final cacheFile = steamCacheFile();
  final familyFuture = fetchFamilyGames(session.accessToken, session.id);
  final owned = await fetchOwnedGames(session.accessToken, session.id);
  final client = await fetchClientApps(session.accessToken);
  final family = await familyFuture;
  var games = owned;
  if (client != null) games = mergeSteamGames(games, client);
  if (family != null) games = mergeSteamGames(games, family);
  try {
    await _storeGamesCache(cacheFile, session.id, games);
  } catch (_) {}
  return games;
}

Future<SteamDetails> steamGameDetails(int appid) async {
  final session = await _readSession(steamSessionFile()) ?? _SteamSession();
  final cacheFile = steamCacheFile();
  final fresh = await _cachedDetails(cacheFile, session.id, appid, detailsMaxAge);
  if (fresh != null) return fresh;

  final localLogo = localLibraryLogo(appid);
  Future<String?>? remoteLogo;
  if (localLogo == null) {
    remoteLogo = fetchSteamcmdLogo(appid);
  }

  SteamDetails details;
  try {
    details = await fetchStoreDetails(appid);
  } catch (e) {
    final cached = await _cachedDetails(cacheFile, session.id, appid, null);
    if (cached != null) return cached;
    rethrow;
  }
  if (details.logo == null || isPlainLogo(appid, details.logo!)) {
    final hashed = localLogo ?? (remoteLogo == null ? null : await remoteLogo);
    if (hashed != null) details.logo = hashed;
  }
  if (details.achievementTotal != null) {
    final data = await fetchSteamAchievements(
      appid,
      session.id,
      session.webCookie,
    );
    if (data != null) {
      final total = data.total ?? details.achievementTotal!;
      if (total > 0) details.achievementTotal = total;
      if (data.items.isNotEmpty) details.achievementItems = data.items;
      if (data.unlocked != null) {
        final count = data.unlocked! < total ? data.unlocked! : total;
        details.achievements = [count, total];
      }
    }
  }
  try {
    await _storeDetailsCache(cacheFile, session.id, appid, details);
  } catch (_) {}
  return details;
}

Future<void> steamLogout({Directory? dir}) async {
  _SteamSession? active;
  try {
    active = await _readSession(steamSessionFile(dir));
  } catch (_) {}
  try {
    await steamSessionFile(dir).delete();
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode != 2) {
      throw PlatformExceptionText('Could not log out of Steam: ${e.message}');
    }
  }
  try {
    await steamCacheFile(dir).delete();
  } catch (_) {}
  if (active != null && active.id.isNotEmpty) {
    final path = steamAccountsFile(dir);
    final saved = await _readAccounts(path);
    final next = [
      for (final session in saved)
        if (session.id != active.id) session,
    ];
    if (next.length != saved.length) await _writeAccounts(path, next);
  }
}
