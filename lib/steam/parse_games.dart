part of '../steam.dart';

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

