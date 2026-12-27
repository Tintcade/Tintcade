part of '../steam.dart';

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

