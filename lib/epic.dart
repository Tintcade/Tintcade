import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'achievements.dart';
import 'paths.dart';
import 'platform.dart' show PlatformExceptionText, epicLoginResult;

String get _legendaryExecutable => Platform.isLinux
    ? '${File(Platform.resolvedExecutable).parent.path}/libexec/legendary'
    : 'legendary';

String legendaryRoot() {
  final env = Platform.environment;
  final explicit = env['LEGENDARY_CONFIG_PATH']?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
  if (Platform.isWindows) {
    final appData = env['APPDATA'] ?? '$home\\AppData\\Roaming';
    return '$appData\\legendary';
  }
  if (Platform.isMacOS) {
    return '$home/Library/Application Support/legendary';
  }
  final config = env['XDG_CONFIG_HOME'] ?? '$home/.config';
  return '$config/legendary';
}

class EpicAccount {
  const EpicAccount({required this.name, required this.id});

  final String name;
  final String id;
}

class EpicEntry {
  const EpicEntry(
    this.app,
    this.title, {
    this.cover,
    this.wide,
    this.background,
    this.logo,
    this.description = '',
    this.installPath,
    this.executable,
    this.launcher = 'legendary',
  });

  final String app;
  final String title;
  final String? cover, wide, background, logo, installPath, executable;
  final String description;
  final String launcher;

  int get id {
    var hash = 5381;
    for (final byte in utf8.encode(app)) {
      hash = (hash * 33 + byte) & 0x000fffffffffffff;
    }
    return 0x100000000 + hash;
  }

  Future<void> launch() async {
    if (launcher == 'legendary') {
      await Process.start(
        _legendaryExecutable,
        ['launch', app],
        environment: {'LEGENDARY_CONFIG_PATH': legendaryRoot()},
        mode: ProcessStartMode.detached,
      );
      return;
    }
    final encoded = Uri.encodeComponent(app);
    final uri = 'com.epicgames.launcher://apps/$encoded?action=launch&silent=true';
    final opener = Platform.isWindows
        ? 'rundll32.exe'
        : Platform.isMacOS
            ? 'open'
            : 'xdg-open';
    final result = await Process.run(opener, [
      if (Platform.isWindows) 'url.dll,FileProtocolHandler',
      uri,
    ]);
    if (result.exitCode != 0) {
      throw Exception('Could not open the Epic game in its launcher.');
    }
  }
}

Future<dynamic> _json(File file) async {
  try {
    return jsonDecode(await file.readAsString());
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

Future<({int code, String out, String err})> _runLegendary(
  List<String> args, {
  Duration timeout = const Duration(minutes: 2),
  String? root,
}) async {
  final configRoot = root ?? legendaryRoot();
  final process = await Process.start(
    _legendaryExecutable,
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
}) async {
  final assets = await _json(File('${root.path}/assets.json'));
  final installs = await _json(File('${root.path}/installed.json'));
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
    final record = await _json(File('${root.path}/metadata/$app.json'));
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

EpicAccount? _epicAccountFromUser(Map raw) {
  final name = _text(raw['displayName']) ??
      _text(raw['display_name']) ??
      _text(raw['email']);
  final id = _text(raw['account_id']) ?? _text(raw['accountId']) ?? '';
  if (name == null && id.isEmpty) return null;
  return EpicAccount(name: name ?? 'Epic player', id: id);
}

Future<List<Map<String, dynamic>>> _readSavedEpicAccounts(File file) async {
  final raw = await _json(file);
  if (raw is! Map || raw['accounts'] is! List) return [];
  final out = <Map<String, dynamic>>[];
  for (final item in raw['accounts'] as List) {
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    final id = _text(map['id']) ?? '';
    final user = map['user'];
    if (id.isEmpty || user is! Map) continue;
    out.add({
      'id': id,
      'name': _text(map['name']) ?? 'Epic player',
      'user': Map<String, dynamic>.from(user),
    });
  }
  return out;
}

Future<void> _writeSavedEpicAccounts(
  File file,
  List<Map<String, dynamic>> accounts,
) async {
  try {
    await file.parent.create(recursive: true);
    final json =
        const JsonEncoder.withIndent('  ').convert({'accounts': accounts});
    final temp = File('${file.path}.tmp');
    await temp.writeAsString('$json\n');
    await temp.rename(file.path);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', file.path]);
      } catch (_) {}
    }
  } catch (_) {}
}

Future<EpicAccount?> _rememberCurrentEpic({
  Directory? config,
  String? root,
}) async {
  final raw = await _json(File('${root ?? legendaryRoot()}/user.json'));
  if (raw is! Map) return null;
  final user = Map<String, dynamic>.from(raw);
  final account = _epicAccountFromUser(user);
  if (account == null) return null;
  final id = account.id.isNotEmpty ? account.id : account.name;
  final file = epicAccountsFile(config);
  final saved = await _readSavedEpicAccounts(file);
  final next = <Map<String, dynamic>>[
    for (final item in saved)
      if (item['id'] != id) item,
    {'id': id, 'name': account.name, 'user': user},
  ];
  await _writeSavedEpicAccounts(file, next);
  return account;
}

Future<EpicAccount?> epicAccount() async {
  final raw = await _json(File('${legendaryRoot()}/user.json'));
  if (raw is! Map) return null;
  return _epicAccountFromUser(raw);
}

Future<List<EpicAccount>> epicSavedAccounts({
  Directory? config,
  String? root,
}) async {
  final accounts = <String, EpicAccount>{};
  for (final item in await _readSavedEpicAccounts(epicAccountsFile(config))) {
    final id = _text(item['id']) ?? '';
    final name = _text(item['name']) ?? 'Epic player';
    if (id.isNotEmpty) accounts[id] = EpicAccount(name: name, id: id);
  }
  final raw = await _json(File('${root ?? legendaryRoot()}/user.json'));
  if (raw is Map) {
    final active = _epicAccountFromUser(raw);
    if (active != null) {
      accounts[active.id.isNotEmpty ? active.id : active.name] = active;
    }
  }
  return accounts.values.toList();
}

Future<EpicAccount> switchEpicAccount(
  String accountId, {
  Directory? config,
  String? root,
}) async {
  final base = root ?? legendaryRoot();
  final saved = await _readSavedEpicAccounts(epicAccountsFile(config));
  Map<String, dynamic>? target;
  for (final item in saved) {
    if (item['id'] == accountId) {
      target = item;
      break;
    }
  }
  final user = target?['user'];
  if (target == null || user is! Map) {
    throw PlatformExceptionText('That Epic account is no longer saved.');
  }
  await _rememberCurrentEpic(config: config, root: base);
  final rootDir = Directory(base);
  await rootDir.create(recursive: true);
  final file = File('${rootDir.path}/user.json');
  final json = const JsonEncoder.withIndent('  ')
      .convert(Map<String, dynamic>.from(user));
  await file.writeAsString('$json\n');
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }
  _achievementCache.clear();
  return _epicAccountFromUser(Map<String, dynamic>.from(user)) ??
      EpicAccount(name: _text(target['name']) ?? 'Epic player', id: accountId);
}

Future<void> _restoreEpicAuth(File userFile, List<int> bytes) async {
  try {
    await userFile.parent.create(recursive: true);
    await userFile.writeAsBytes(bytes);
  } catch (_) {}
}

Future<void> _clearEpicAuth(String root) async {
  final user = File('$root/user.json');
  if (!await user.exists()) return;
  try {
    await _runLegendary(
      ['auth', '--delete'],
      timeout: const Duration(seconds: 30),
      root: root,
    );
  } catch (_) {}
  if (await user.exists()) {
    try {
      await user.delete();
    } catch (_) {}
  }
}

Future<EpicAccount> _completeEpicAuth(List<String> args) async {
  final root = legendaryRoot();
  final userFile = File('$root/user.json');
  final previous =
      await userFile.exists() ? await userFile.readAsBytes() : null;
  if (previous != null) {
    await _rememberCurrentEpic(root: root);
    await _clearEpicAuth(root);
  }
  ({int code, String out, String err}) result;
  try {
    result = await _runLegendary(args);
  } catch (_) {
    if (previous != null) await _restoreEpicAuth(userFile, previous);
    rethrow;
  }
  final account = await epicAccount();
  if (result.code == 0 && account != null) {
    await _rememberCurrentEpic(root: root);
    _achievementCache.clear();
    return account;
  }
  if (previous != null) await _restoreEpicAuth(userFile, previous);
  final output = '${result.out}\n${result.err}'.toLowerCase();
  if (output.contains('corrective_action_required')) {
    throw PlatformExceptionText(
      'Epic needs a security step first. Open Epic Games, finish it, then try again.',
    );
  }
  if (output.contains('exchange_code_not_found') ||
      output.contains('authorization_code_not_found') ||
      output.contains('invalid_grant') ||
      output.contains('invalid_exchange_code')) {
    throw PlatformExceptionText('Epic sign-in code expired or was already used. Try again.');
  }
  throw PlatformExceptionText('Epic sign-in failed. Try again.');
}

Future<EpicAccount> epicLogin() async {
  final response = await epicLoginResult();
  final mark = response.indexOf(':');
  if (mark <= 0) {
    throw PlatformExceptionText('Epic did not return a login code. Try again.');
  }
  final kind = response.substring(0, mark);
  final value = response.substring(mark + 1).trim();
  if (value.isEmpty) {
    throw PlatformExceptionText('Epic did not return a login code. Try again.');
  }
  final args = kind == 'sid'
      ? ['auth', '--sid', value]
      : kind == 'code'
          ? ['auth', '--code', value]
          : ['auth', '--token', value];
  return _completeEpicAuth(args);
}

const epicLoginPageUrl = 'https://legendary.gl/epiclogin';

Future<bool> openEpicLoginPage() async {
  try {
    final opener = Platform.isWindows
        ? 'rundll32.exe'
        : Platform.isMacOS
            ? 'open'
            : 'xdg-open';
    final args = Platform.isWindows
        ? ['url.dll,FileProtocolHandler', epicLoginPageUrl]
        : [epicLoginPageUrl];
    await Process.start(opener, args, mode: ProcessStartMode.detached);
    return true;
  } catch (_) {
    return false;
  }
}

Future<EpicAccount> epicLoginWithCode(String raw) async {
  var value = raw.trim();
  if (value.isEmpty) {
    throw PlatformExceptionText('Paste the authorizationCode value first.');
  }
  if (value.startsWith('{')) {
    try {
      final map = jsonDecode(value);
      if (map is Map) {
        final authCode = _text(map['authorizationCode']);
        final exchangeCode = _text(map['exchangeCode']);
        if (authCode != null) {
          return await _completeEpicAuth(['auth', '--code', authCode]);
        }
        if (exchangeCode != null) {
          return await _completeEpicAuth(['auth', '--token', exchangeCode]);
        }
      }
    } on FormatException {
      // Fall through and show the invalid input message.
    }
    throw PlatformExceptionText(
      'Could not read that code. Paste the authorizationCode value.',
    );
  }
  value = value.replaceAll(RegExp(r'^"+|"+$'), '').trim();
  if (value.isEmpty || value.contains(' ')) {
    throw PlatformExceptionText(
      'Could not read that code. Paste the authorizationCode value.',
    );
  }
  return _completeEpicAuth(['auth', '--code', value]);
}

Future<void> epicLogout({Directory? config, String? root}) async {
  final base = root ?? legendaryRoot();
  final user = File('$base/user.json');
  EpicAccount? active;
  final raw = await _json(user);
  if (raw is Map) {
    final found = _epicAccountFromUser(raw);
    if (found != null) {
      active = found.id.isEmpty
          ? EpicAccount(name: found.name, id: found.name)
          : found;
    }
  }
  await _clearEpicAuth(base);
  if (active != null) {
    final file = epicAccountsFile(config);
    final saved = await _readSavedEpicAccounts(file);
    final next = [
      for (final item in saved)
        if (item['id'] != active.id) item,
    ];
    if (next.length != saved.length) await _writeSavedEpicAccounts(file, next);
  }
  _achievementCache.clear();
}

Future<void> refreshLegendaryLibrary() async {
  final root = legendaryRoot();
  final user = File('$root/user.json');
  if (!await user.exists()) {
    throw PlatformExceptionText('Log in to Epic Games first.');
  }
  final result = await _runLegendary(
    ['list', '--include-non-installable'],
    timeout: const Duration(minutes: 2),
  );
  if (result.code != 0) {
    throw PlatformExceptionText(
      'Legendary could not refresh your Epic library. Check your connection and try again.',
    );
  }
}

Future<List<EpicEntry>> loadEpicLibrary() async {
  final root = Directory(legendaryRoot());
  if (!await File('${root.path}/user.json').exists()) return [];
  return legendaryLibrary(root, launcher: 'legendary');
}

final Map<String, ({DateTime at, AchievementSet? set})> _achievementCache = {};

Future<AchievementSet?> loadEpicAchievements(EpicEntry entry) async {
  final root = legendaryRoot();
  final key = '$root|${entry.app}';
  final cached = _achievementCache[key];
  if (cached != null &&
      DateTime.now().difference(cached.at) < const Duration(minutes: 15)) {
    return cached.set;
  }
  if (await epicAccount() == null) return null;
  try {
    final result = await _runLegendary(
      ['achievements', entry.app, '--json'],
      timeout: const Duration(seconds: 45),
    );
    if (result.code != 0) return null;
    final start = result.out.indexOf('{');
    final end = result.out.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    final rootMap = jsonDecode(result.out.substring(start, end + 1));
    if (rootMap is! Map) return null;
    final items = <GameAchievement>[];
    for (final group in [
      'completed',
      'in_progress',
      'uninitiated',
      'hidden',
    ]) {
      final list = rootMap[group];
      if (list is! List) continue;
      for (final raw in list.whereType<Map>()) {
        final unlocked = raw['unlocked'] == true;
        final hidden = raw['hidden'] == true;
        final title = _text(raw['display_name']) ??
            _text(raw['displayName']) ??
            _text(raw['name']) ??
            'Achievement';
        final description = _text(raw['description']) ?? '';
        final unlockDate = _text(raw['unlock_date']);
        items.add(GameAchievement(
          id: _text(raw['name']) ?? title,
          title: title,
          description: description.isEmpty && hidden && !unlocked
              ? 'Hidden achievement'
              : description,
          icon: _image(raw['icon_link']) ?? _image(raw['iconLink']),
          unlocked: unlocked,
          unlockedAt: unlockDate == null ? null : _dateOnly(unlockDate),
          hidden: hidden,
          store: 'Epic',
        ));
      }
    }
    final total = _int(rootMap['total_achievements']) ?? items.length;
    final unlockedCount = _int(rootMap['user_unlocked']) ??
        items.where((item) => item.unlocked).length;
    final set = AchievementSet(
      items: items,
      unlocked: total == 0 ? 0 : unlockedCount,
      total: total,
    );
    _achievementCache[key] = (at: DateTime.now(), set: set);
    return set;
  } catch (_) {
    return null;
  }
}

String? _dateOnly(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null) return null;
  final local = parsed.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}
