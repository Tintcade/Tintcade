part of '../epic.dart';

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

