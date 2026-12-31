part of '../steam.dart';

/// Stands for the small icon of a game, whose address only Steam knows.
String steamIconUrl(int appid) => 'steam-icon:$appid';

/// Finds the pictures of Steam games. The addresses made from a game's number
/// are only right for some of them, but Steam keeps those of its library on
/// this computer, and tells where the others are.
class SteamArt {
  SteamArt({this._root = _currentSteamRoot, this._ask = _askArt});

  final Future<String?> Function() _root;
  final Future<Map<int, Map<String, String>>> Function(List<int> appids) _ask;

  static final _address = RegExp(
    r'/steam/apps/(\d+)/(library_600x900\.jpg|header\.jpg|library_hero\.jpg|logo\.png)$',
  );

  /// The names Steam gives them on disk, and in its answers.
  static const _names = {
    'library_600x900.jpg': (
      ['library_600x900.jpg', 'library_capsule.jpg'],
      'library_capsule',
    ),
    'header.jpg': (['library_header.jpg', 'header.jpg'], 'header'),
    'library_hero.jpg': (['library_hero.jpg'], 'library_hero'),
    'logo.png': (['logo.png'], 'logo'),
    'icon': (<String>[], 'community_icon'),
  };

  static final _iconFile = RegExp(r'^[0-9a-f]{40}\.jpg$');

  static (int, String)? _picture(String url) {
    if (url.startsWith('steam-icon:')) {
      final appid = int.tryParse(url.substring(11));
      return appid == null ? null : (appid, 'icon');
    }
    final match = _address.firstMatch(url);
    final appid = int.tryParse(match?.group(1) ?? '');
    return appid == null ? null : (appid, match!.group(2)!);
  }

  Future<String?>? _found;
  final _since = Stopwatch();

  /// Which Steam is used rarely changes, and every picture asks for it.
  Future<String?> _folder() {
    if (_found == null || _since.elapsed > const Duration(seconds: 30)) {
      _since
        ..reset()
        ..start();
      _found = _root();
    }
    return _found!;
  }

  /// The picture of [url] on this computer, or null.
  Future<File?> onDisk(String url) async {
    final wanted = _picture(url);
    if (wanted == null) return null;
    final (appid, name) = wanted;
    try {
      final root = await _folder();
      if (root == null) return null;
      final folder = Directory('$root/appcache/librarycache/$appid');
      final files = <String, List<File>>{};
      await for (final entry in folder.list()) {
        if (entry is File) {
          final file = entry.uri.pathSegments.last;
          (files[_iconFile.hasMatch(file) ? 'icon' : file] ??= []).add(entry);
        } else if (entry is Directory && name != 'icon') {
          // Newer pictures are in a folder of their own.
          await for (final file in entry.list()) {
            if (file is File) {
              (files[file.uri.pathSegments.last] ??= []).add(file);
            }
          }
        }
      }
      final names = name == 'icon' ? const ['icon'] : _names[name]!.$1;
      for (final name in names) {
        final found = files[name];
        if (found == null) continue;
        if (found.length == 1) return found.single;
        // Steam leaves the one from before an update there.
        return ([
          for (final file in found) (file, (await file.stat()).modified),
        ]..sort((a, b) => b.$2.compareTo(a.$2)))
            .first
            .$1;
      }
    } on FileSystemException {
      // Steam never showed this game.
    }
    return null;
  }

  final _known = <int, Map<String, String>>{};
  final _wanted = <int>{};
  Future<void>? _asking;

  /// Where the picture of [url] is, asked from Steam. Null when it has none.
  Future<String?> elsewhere(String url) async {
    final wanted = _picture(url);
    if (wanted == null) return null;
    final (appid, name) = wanted;
    if (!_known.containsKey(appid)) {
      _wanted.add(appid);
      // The pictures of a page are asked for together.
      await (_asking ??= Future.delayed(const Duration(milliseconds: 60), () async {
        final appids = _wanted.toList();
        _wanted.clear();
        _asking = null;
        for (var start = 0; start < appids.length; start += 50) {
          final part = appids.skip(start).take(50).toList();
          try {
            final found = await _ask(part);
            for (final appid in part) {
              _known[appid] = found[appid] ?? const {};
            }
          } catch (_) {
            // They are asked for again when they are shown the next time.
          }
        }
      }));
    }
    final found = _known[appid]?[_names[name]!.$2];
    return found == url ? null : found;
  }
}

Future<Map<int, Map<String, String>>> _askArt(List<int> appids) async {
  final reply = await webGet(
    Uri.https('api.steampowered.com', '/IStoreBrowseService/GetItems/v1/', {
      'input_json': jsonEncode({
        'ids': [
          for (final appid in appids) {'appid': appid},
        ],
        'context': {'language': 'english', 'country_code': 'US'},
        'data_request': {'include_assets': true},
      }),
    }),
  );
  if (reply.status != 200) throw const HttpException('No answer from Steam.');
  return parseSteamArt(reply.text);
}

/// The addresses of the pictures of each game.
Map<int, Map<String, String>> parseSteamArt(String text) {
  final found = <int, Map<String, String>>{};
  final response = _asMap(_asMap(jsonDecode(text))['response']);
  for (final raw in _asList(response['store_items']) ?? const []) {
    final item = _asMap(raw);
    final appid = _asInt(item['appid']);
    if (appid == null) continue;
    final assets = _asMap(item['assets']);
    final format = _nonEmpty(assets['asset_url_format']);
    final icon = _nonEmpty(assets['community_icon']);
    found[appid] = {
      if (format != null)
        for (final name in ['library_capsule', 'header', 'library_hero', 'logo'])
          if (_nonEmpty(assets[name]) case final file?
              // What Steam says for a game that never got one.
              when file != 'portrait.png')
            name: 'https://shared.fastly.steamstatic.com/store_item_assets/'
                '${format.replaceFirst(r'${FILENAME}', file)}',
      if (icon != null) 'community_icon': ?iconFromHash(appid, icon),
    };
  }
  return found;
}

SteamArt steamArt = SteamArt();
