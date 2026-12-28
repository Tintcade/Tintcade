part of '../steam.dart';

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

List<String> _linuxSteamRoots(String home) => [
  '$home/.steam/steam',
  '$home/.steam/root',
  '$home/.local/share/Steam',
  '$home/.var/app/com.valvesoftware.Steam/.local/share/Steam',
];

List<String> steamInstallRoots() {
  final roots = <String>[];
  final env = Platform.environment;
  final home = env['HOME'];
  if (home != null) {
    roots.addAll([
      ..._linuxSteamRoots(home),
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

