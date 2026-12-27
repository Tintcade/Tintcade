import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'platform.dart' show PlatformExceptionText;
import 'steam.dart' show steamTitleKey;

const steamGridDbApi = 'https://www.steamgriddb.com/api/v2';

class SgdbGame {
  const SgdbGame({required this.id, required this.name});

  final int id;
  final String name;
}

class SgdbImage {
  const SgdbImage({
    required this.url,
    required this.thumb,
    this.width,
    this.height,
  });

  final String url;
  final String thumb;
  final int? width;
  final int? height;
}

dynamic _decode(String body) {
  if (body.trim().isEmpty) return null;
  try {
    return jsonDecode(body);
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> _asMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String? _asText(dynamic value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? parseSgdbGameId(String body) {
  final root = _asMap(_decode(body));
  if (root['success'] == false) return null;
  final id = _asInt(_asMap(root['data'])['id']);
  return id != null && id > 0 ? id : null;
}

List<SgdbGame> parseSgdbGames(String body) {
  final root = _asMap(_decode(body));
  final data = root['data'];
  if (data is! List) return const [];
  final games = <SgdbGame>[];
  for (final item in data) {
    final map = _asMap(item);
    final id = _asInt(map['id']);
    final name = _asText(map['name']);
    if (id != null && id > 0 && name != null) {
      games.add(SgdbGame(id: id, name: name));
    }
  }
  return games;
}

int? pickSgdbGameId(List<SgdbGame> games, String title) {
  final key = steamTitleKey(title);
  if (key.isEmpty) return null;
  for (final game in games) {
    if (steamTitleKey(game.name) == key) return game.id;
  }
  for (final game in games) {
    final nameKey = steamTitleKey(game.name);
    if (nameKey.isEmpty) continue;
    if (nameKey.startsWith(key) || key.startsWith(nameKey)) return game.id;
  }
  return null;
}

List<SgdbImage> parseSgdbImages(String body) {
  final root = _asMap(_decode(body));
  final data = root['data'];
  if (data is! List) return const [];
  final images = <SgdbImage>[];
  for (final item in data) {
    final map = _asMap(item);
    final url = _asText(map['url']);
    if (url == null ||
        !(url.startsWith('https://') || url.startsWith('http://'))) {
      continue;
    }
    final thumb = _asText(map['thumb']) ?? url;
    images.add(SgdbImage(
      url: url,
      thumb: thumb,
      width: _asInt(map['width']),
      height: _asInt(map['height']),
    ));
  }
  return images;
}

Future<String> _sgdbGet(
  String url,
  String apiKey, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
    request.headers.set('User-Agent', 'Tintcade/0.1');
    request.headers.set('Authorization', 'Bearer $apiKey');
    final response = await request.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
    }
    final body = utf8.decode(builder.takeBytes(), allowMalformed: true);
    final status = response.statusCode;
    if (status == 401 || status == 403) {
      throw PlatformExceptionText(
        'SteamGridDB API key is not valid. Check Settings > Library.',
      );
    }
    if (status == 404) return '';
    if (status == 429) {
      throw PlatformExceptionText(
        'SteamGridDB is busy. Try again in a moment.',
      );
    }
    if (status < 200 || status >= 300) {
      throw PlatformExceptionText(
        'SteamGridDB could not load art (error $status).',
      );
    }
    return body;
  } on PlatformExceptionText {
    rethrow;
  } on TimeoutException {
    throw PlatformExceptionText(
      'SteamGridDB took too long to answer. Try again.',
    );
  } catch (_) {
    throw PlatformExceptionText(
      'Could not reach SteamGridDB. Check your internet connection.',
    );
  } finally {
    client.close(force: true);
  }
}

final Map<String, Future<int?>> _gameIds = {};

Future<int?> sgdbGameId({
  required String apiKey,
  required String name,
  int? steamAppId,
}) async {
  final key = '$apiKey|${steamAppId ?? steamTitleKey(name)}';
  final existing = _gameIds[key];
  if (existing != null) return existing;
  final future = _resolveGameId(
    apiKey: apiKey,
    name: name,
    steamAppId: steamAppId,
  );
  _gameIds[key] = future;
  try {
    return await future;
  } catch (_) {
    if (identical(_gameIds[key], future)) _gameIds.remove(key);
    rethrow;
  }
}

Future<int?> _resolveGameId({
  required String apiKey,
  required String name,
  int? steamAppId,
}) async {
  int? id;
  if (steamAppId != null && steamAppId > 0) {
    final body = await _sgdbGet(
      '$steamGridDbApi/games/steam/$steamAppId',
      apiKey,
    );
    id = parseSgdbGameId(body);
  }
  if (id == null) {
    final term = name.trim();
    if (term.isEmpty) return null;
    final body = await _sgdbGet(
      '$steamGridDbApi/search/autocomplete/${Uri.encodeComponent(term)}',
      apiKey,
    );
    id = pickSgdbGameId(parseSgdbGames(body), term);
  }
  return id;
}

Future<List<SgdbImage>> sgdbArt({
  required String apiKey,
  required String slot,
  required String name,
  int? steamAppId,
}) async {
  final gameId = await sgdbGameId(
    apiKey: apiKey,
    name: name,
    steamAppId: steamAppId,
  );
  if (gameId == null) return const [];
  final query = switch (slot) {
    'background' =>
      'heroes/game/$gameId?dimensions=3840x1240,1920x620,1600x650&mimes=image/png,image/jpeg,image/webp&types=static&limit=12',
    'wide' =>
      'grids/game/$gameId?dimensions=920x430&mimes=image/png,image/jpeg,image/webp&types=static&limit=12',
    'logo' => 'logos/game/$gameId?mimes=image/png&types=static&limit=12',
    'icon' => 'icons/game/$gameId?mimes=image/png&types=static&limit=12',
    _ =>
      'grids/game/$gameId?dimensions=600x900&mimes=image/png,image/jpeg,image/webp&types=static&limit=20',
  };
  final body = await _sgdbGet('$steamGridDbApi/$query', apiKey);
  return parseSgdbImages(body);
}
