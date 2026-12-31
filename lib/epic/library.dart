part of '../epic.dart';

dynamic _json(File file) {
  try {
    return jsonDecode(file.readAsStringSync());
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

String? _text(dynamic value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _int(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String? _image(dynamic value) {
  final uri = Uri.tryParse(_text(value) ?? '');
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
      ? uri.toString()
      : null;
}

String? _resizeEpic(String? url, int width) {
  if (url == null) return null;
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.host.endsWith('epicgames.com')) return url;
  final query = Map<String, String>.from(uri.queryParameters);
  query['w'] = '$width';
  query['resize'] = '1';
  query.remove('h');
  return uri.replace(queryParameters: query).toString();
}

/// An Epic image scaled to [width], or null when [value] is not an https URL.
String? epicArt(dynamic value, int width) => _resizeEpic(_image(value), width);

Future<({int code, String out, String err})> _runLegendary(
  List<String> args, {
  Duration timeout = const Duration(minutes: 2),
  String? root,
}) async {
  final configRoot = root ?? legendaryRoot();
  final process = await Process.start(
    legendaryExecutable,
    args,
    environment: {...Platform.environment, 'LEGENDARY_CONFIG_PATH': configRoot},
  );
  final outFuture = process.stdout.transform(utf8.decoder).join();
  final errFuture = process.stderr.transform(utf8.decoder).join();
  await process.stdin.close();
  final code = await process.exitCode.timeout(
    timeout,
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
  return (code: code, out: await outFuture, err: await errFuture);
}

Future<List<EpicEntry>> legendaryLibrary(
  Directory root, {
  String launcher = 'legendary',
}) =>
    _readEpicLibrary(root.path, launcher);

// Separate, so the isolate gets nothing but these two values. There is a file
// for every game.
Future<List<EpicEntry>> _readEpicLibrary(String root, String launcher) =>
    Isolate.run(() => _epicGames(Directory(root), launcher));

/// Compares what is installed with what Legendary last heard from Epic.
bool _outdated(Map install, dynamic record, dynamic assets, String app) {
  final have = _text(install['version']);
  final platform = _text(install['platform']) ?? 'Windows';
  String? latest;
  final infos = record is Map ? record['asset_infos'] : null;
  final info = infos is Map ? infos[platform] : null;
  if (info is Map) latest = _text(info['build_version']);
  final listed = assets is Map ? assets[platform] : null;
  if (listed is List) {
    for (final asset in listed.whereType<Map>()) {
      if (asset['app_name'] == app) {
        latest = _text(asset['build_version']) ?? latest;
      }
    }
  }
  return have != null && latest != null && have != latest;
}

bool _keepsSaves(dynamic meta) {
  final more = meta is Map ? meta['customAttributes'] : null;
  final folder = more is Map ? more['CloudSaveFolder'] : null;
  return folder is Map && _text(folder['value']) != null;
}

List<EpicEntry> _epicGames(Directory root, String launcher) {
  final assets = _json(File('${root.path}/assets.json'));
  final installs = _json(File('${root.path}/installed.json'));
  final apps = <String>{
    if (installs is Map) ...installs.keys.whereType<String>(),
    if (assets is Map)
      for (final list in assets.values.whereType<List>())
        for (final asset in list.whereType<Map>())
          if (asset['app_name'] is String) asset['app_name'] as String,
  };
  final games = <EpicEntry>[];
  for (final app in apps) {
    if (app.isEmpty || app.contains(RegExp(r'[/\\]')) || app.startsWith('-')) {
      continue;
    }
    final record = _json(File('${root.path}/metadata/$app.json'));
    final meta = record is Map ? record['metadata'] : null;
    final install = installs is Map ? installs[app] : null;
    if (install is Map && install['is_dlc'] == true) continue;
    if (meta is Map && meta['mainGameItem'] != null) continue;
    final title = _text(meta is Map ? meta['title'] : null) ??
        _text(record is Map ? record['app_title'] : null) ??
        _text(install is Map ? install['title'] : null);
    if (title == null) continue;
    final images = <String, String>{};
    String? featuredMedia;
    final keys = meta is Map ? meta['keyImages'] : null;
    if (keys is List) {
      for (final item in keys.whereType<Map>()) {
        final url = _image(item['url']);
        final type = item['type'] is String ? item['type'] as String : '';
        if (url != null && type.isNotEmpty) {
          images[type] = url;
          if (type == 'featuredMedia') featuredMedia ??= url;
        }
      }
    }
    final rawFeatured = meta is Map ? meta['featuredMedia'] : null;
    if (featuredMedia == null && rawFeatured is List) {
      for (final item in rawFeatured) {
        final url = item is Map
            ? _image(item['url'] ?? item['src'])
            : _image(item);
        if (url != null) {
          featuredMedia = url;
          break;
        }
      }
    }
    final wide = images['DieselGameBox'] ??
        images['OfferImageWide'] ??
        images['DieselGameBoxWide'] ??
        featuredMedia;
    final description = meta is Map
        ? (_text(meta['description']) ?? _text(meta['longDescription']) ?? '')
        : '';
    games.add(
      EpicEntry(
        app,
        title,
        description: description,
        launcher: launcher,
        outdated: install is Map && _outdated(install, record, assets, app),
        cloudSaves: launcher == 'legendary' && _keepsSaves(meta),
        executable: _text(install is Map ? install['executable'] : null),
        installPath: _text(install is Map ? install['install_path'] : null),
        cover: _resizeEpic(
          images['DieselGameBoxTall'] ??
              images['OfferImageTall'] ??
              images['Thumbnail'] ??
              wide,
          600,
        ),
        wide: _resizeEpic(wide, 960),
        background: _resizeEpic(featuredMedia ?? wide, 1920),
        logo: _resizeEpic(
          images['DieselGameBoxLogo'] ??
              images['ProductLogo'] ??
              images['DieselGameLogo'] ??
              images['Logo'],
          600,
        ),
      ),
    );
  }
  return games;
}

