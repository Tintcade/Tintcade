part of '../steam.dart';

String? aureliaErrorText(String output) {
  for (final line in const LineSplitter().convert(output).reversed) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) continue;
    try {
      final raw = jsonDecode(trimmed);
      if (raw is Map && raw['error'] is String) {
        final error = (raw['error'] as String).trim();
        final hint = raw['hint'] is String ? (raw['hint'] as String).trim() : '';
        if (error.isEmpty) return hint.isEmpty ? null : hint;
        return hint.isEmpty ? error : '$error $hint';
      }
    } catch (_) {}
  }
  return null;
}

int? _aureliaU32(dynamic value) {
  final n = _asInt(value);
  if (n == null || n < 0) return null;
  return n;
}

String? _aureliaText(dynamic value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}

Future<String> _runAurelia(
  List<String> args, {
  Directory? configDir,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final binary = await integratedSteam.ensureBinary();
  final dir = configDir ?? await activeAureliaDirectory();
  final result = await Process.run(
    binary,
    [...args, '--json'],
    environment: {
      'AURELIA_CONFIG_DIR': dir.path,
      'AURELIA_NO_DAEMON': '1',
    },
  ).timeout(timeout);
  final stdoutText = result.stdout is String ? result.stdout as String : '';
  final stderrText = result.stderr is String ? result.stderr as String : '';
  if (result.exitCode != 0) {
    throw PlatformExceptionText(
      aureliaErrorText(stderrText) ??
          aureliaErrorText(stdoutText) ??
          (stderrText.trim().isNotEmpty
              ? stderrText.trim()
              : 'Aurelia could not complete the request.'),
    );
  }
  return stdoutText;
}

Future<Directory> activeAureliaDirectory() async =>
    aureliaAccountDir(await _activeSteamAccountId());

Future<Directory> aureliaLibrary(Directory account) async {
  final output = await _runAurelia(['config', 'show'], configDir: account);
  final path = _aureliaText(jsonDecode(output)['steam_library_path']);
  if (path == null) throw PlatformExceptionText('No Steam library configured.');
  return Directory(path);
}

Future<String> _activeSteamAccountId() async {
  final session = await _readSession(steamSessionFile());
  if (session == null ||
      session.id.isEmpty ||
      !await aureliaAccountDir(session.id).exists()) {
    throw PlatformExceptionText('Log in to Steam first.');
  }
  return session.id;
}

({String id, String account})? parseAureliaLoginResult(String output) {
  for (final line in const LineSplitter().convert(output).reversed) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) continue;
    try {
      final raw = jsonDecode(trimmed);
      if (raw is! Map || raw['event'] != 'result' || raw['ok'] != true) {
        continue;
      }
      final id = _aureliaText(raw['steam_id'] is num
          ? raw['steam_id'].toString()
          : raw['steam_id']);
      if (id == null || id.isEmpty) continue;
      return (id: id, account: _aureliaText(raw['account']) ?? '');
    } catch (_) {}
  }
  return null;
}

({String id, String name, String avatar}) parseAureliaProfile(String body) {
  final map = _asMap(_decodeJson(body));
  return (
    id: _aureliaText(map['steam_id'] is num
            ? map['steam_id'].toString()
            : map['steam_id']) ??
        '',
    name: _aureliaText(map['persona_name']) ?? '',
    avatar: _aureliaText(map['avatar_url']) ?? '',
  );
}

List<SteamGame> parseAureliaList(String body) {
  final raw = _decodeJson(body);
  if (raw is! List) {
    throw PlatformExceptionText('Steam sent an unexpected game list.');
  }
  final games = <SteamGame>[];
  for (final item in raw) {
    final map = _asMap(item);
    final appid = _aureliaU32(map['app_id']);
    final name = map['name'] is String ? (map['name'] as String).trim() : '';
    if (appid == null || appid <= 0 || name.isEmpty) continue;
    games.add(SteamGame(
      appid: appid,
      name: name,
      playtimeMinutes: _aureliaU32(map['playtime_forever_minutes']) ?? 0,
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      icon: null,
      lastPlayedAt: _aureliaU32(map['last_played']),
      installed: map['is_installed'] == true,
      installPath: _aureliaText(map['install_path']),
    ));
  }
  games.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return games;
}

List<GameAchievement> _parseAureliaAchievements(dynamic raw) {
  final list = _asList(raw);
  if (list == null) return const [];
  final items = <GameAchievement>[];
  for (final value in list) {
    final item = _asMap(value);
    final unlocked = item['unlocked'] == true;
    final hidden = item['visible'] == false;
    var description = cleanDescription(_aureliaText(item['description']) ?? '');
    if (hidden && !unlocked && description.isEmpty) {
      description = 'Hidden achievement';
    }
    final icon = unlocked
        ? _aureliaText(item['image_url_unlocked'])
        : _aureliaText(item['image_url_locked']);
    final date = _aureliaText(item['date_unlocked']);
    items.add(GameAchievement(
      id: _aureliaText(item['achievement_id']) ??
          _aureliaText(item['achievement_key']) ??
          '',
      title: _aureliaText(item['name']) ??
          _aureliaText(item['display_name']) ??
          'Achievement',
      description: description,
      icon: icon,
      unlocked: unlocked,
      unlockedAt: date ?? _achievementDate(item['unlock_time']),
      hidden: hidden,
      store: 'Steam',
    ));
  }
  return items;
}

SteamDetails parseAureliaDetails(
  int appid,
  String infoBody,
  String? achievementsBody,
) {
  final info = _asMap(_decodeJson(infoBody));
  if (info.isEmpty) {
    throw PlatformExceptionText('Steam has no store details for this game.');
  }
  final description = info['description'] is String
      ? cleanDescription(info['description'] as String)
      : '';
  final genres = <String>[];
  final extended = _asMap(info['extended']);
  for (final raw in _asList(extended['genres']) ?? const []) {
    if (raw is! String) continue;
    final cleaned = cleanDescription(raw);
    if (cleaned.isNotEmpty) genres.add(cleaned);
  }
  final assets = _asMap(info['assets']);
  final background = _aureliaText(assets['hero']) ??
      _aureliaText(assets['background']) ??
      heroUrl(appid);
  final logo = _aureliaText(assets['logo']);

  int? total;
  int? unlocked;
  List<GameAchievement>? items;
  if (achievementsBody != null && achievementsBody.trim().isNotEmpty) {
    try {
      final data = _asMap(_decodeJson(achievementsBody));
      final parsed = _parseAureliaAchievements(data['achievements']);
      if (parsed.isNotEmpty) {
        items = parsed;
        total = _aureliaU32(data['total']) ?? parsed.length;
        final count = _aureliaU32(data['unlocked']);
        final totalNow = total;
        if (count != null) {
          unlocked = count < 0 ? 0 : (count > totalNow ? totalNow : count);
        }
        if (total == 0) total = null;
      }
    } catch (_) {}
  }
  return SteamDetails(
    description: description,
    genres: genres,
    background: background,
    logo: logo,
    achievementTotal: total,
    achievements: (unlocked != null && total != null) ? [unlocked, total] : null,
    achievementItems: items,
  );
}

String? parseAureliaLoggedInAccount(String output) {
  for (final line in const LineSplitter().convert(output).reversed) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) continue;
    try {
      final raw = jsonDecode(trimmed);
      if (raw is Map && raw['logged_in'] == true) {
        return _aureliaText(raw['account']) ?? '';
      }
    } catch (_) {}
  }
  return null;
}

class AureliaLoginSession {
  AureliaLoginSession({Directory? dir}) : _dir = dir ?? configDir();

  final Directory _dir;
  final ValueNotifier<String?> qrUrl = ValueNotifier(null);
  final ValueNotifier<String?> guardType = ValueNotifier(null);
  final ValueNotifier<String> status = ValueNotifier('');
  Process? _process;
  Future<SteamAccount>? _result;
  bool _cancelled = false;
  bool _finished = false;
  bool _disposed = false;
  bool _passwordLogin = false;

  Future<SteamAccount> startQr() {
    final existing = _result;
    if (existing != null) return existing;
    _passwordLogin = false;
    status.value = 'Starting Steam sign in…';
    final future = _runAttempt(
      args: const [
        'login',
        '--qr',
        '--json',
        '--timeout',
        '300',
        '--device-name',
        'Tintcade',
      ],
      extraEnv: const {},
      qr: true,
    );
    _result = future;
    return future;
  }

  Future<SteamAccount> loginWithPassword({
    required String username,
    required String password,
  }) {
    final existing = _result;
    if (existing != null) return existing;
    _passwordLogin = true;
    status.value = 'Signing in…';
    final future = _runAttempt(
      args: [
        'login',
        '--username',
        username,
        '--json',
        '--device-name',
        'Tintcade',
      ],
      extraEnv: {'AURELIA_PASSWORD': password},
      qr: false,
    );
    _result = future;
    return future;
  }

  Future<SteamAccount> _runAttempt({
    required List<String> args,
    required Map<String, String> extraEnv,
    required bool qr,
  }) async {
    final binary = await integratedSteam.ensureBinary();
    if (_cancelled) {
      throw PlatformExceptionText('Steam login was cancelled.');
    }
    final loginDir = Directory(
      '${aureliaRootDir(_dir).path}/login-${DateTime.now().microsecondsSinceEpoch}',
    );
    await loginDir.create(recursive: true);
    var moved = false;
    try {
      final process = await Process.start(
        binary,
        args,
        environment: {
          'AURELIA_CONFIG_DIR': loginDir.path,
          'AURELIA_NO_DAEMON': '1',
          ...extraEnv,
        },
      );
      _process = process;
      if (_cancelled) {
        process.kill();
        throw PlatformExceptionText('Steam login was cancelled.');
      }
      final outLines = <String>[];
      final errLines = <String>[];
      final outDone = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(outLines.add)
          .asFuture<void>();
      final errDone = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            errLines.add(line);
            _handleEvent(line);
          })
          .asFuture<void>();
      final code = await process.exitCode;
      await Future.wait([outDone, errDone]);
      _finished = true;
      _process = null;
      if (_cancelled) {
        throw PlatformExceptionText('Steam login was cancelled.');
      }
      final stdoutText = outLines.join('\n');
      final stderrText = errLines.join('\n');
      final login = parseAureliaLoginResult(stdoutText);
      final loggedInAccount = parseAureliaLoggedInAccount(stdoutText);
      if (code != 0 || (login == null && loggedInAccount == null)) {
        throw PlatformExceptionText(
          aureliaErrorText(stdoutText) ??
              aureliaErrorText(stderrText) ??
              'Steam login failed.',
        );
      }
      var id = login?.id ?? '';
      var name = login?.account ?? loggedInAccount ?? '';
      var avatar = '';
      try {
        final profileBody = await _runAurelia(
          ['user', 'me'],
          configDir: loginDir,
          timeout: const Duration(seconds: 30),
        );
        final profile = parseAureliaProfile(profileBody);
        if (profile.id.isNotEmpty) id = profile.id;
        if (profile.name.isNotEmpty) name = profile.name;
        avatar = profile.avatar;
      } catch (_) {}
      if (id.isEmpty) {
        throw PlatformExceptionText(
          'Steam did not return the account ID. Try again.',
        );
      }
      if (name.isEmpty) name = id;
      final accountDir = aureliaAccountDir(id, _dir);
      await accountDir.parent.create(recursive: true);
      if (await accountDir.exists()) await accountDir.delete(recursive: true);
      await loginDir.rename(accountDir.path);
      moved = true;
      final session = _SteamSession(id: id, name: name, avatar: avatar);
      await _writeSession(steamSessionFile(_dir), session);
      await _rememberAccount(session, dir: _dir);
      return session.account();
    } finally {
      if (!moved) {
        try {
          if (await loginDir.exists()) await loginDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  void _handleEvent(String line) {
    if (_disposed) return;
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) return;
    try {
      final raw = jsonDecode(trimmed);
      if (raw is! Map) return;
      final event = raw['event'];
      if (event == 'qr_challenge' && raw['url'] is String) {
        qrUrl.value = raw['url'] as String;
        status.value = 'Waiting for you to scan the code…';
      } else if (event == 'qr_scanned') {
        status.value =
            'QR code scanned. Approve the sign-in in the Steam Mobile app.';
      } else if (event == 'awaiting_confirmation') {
        status.value =
            'Signing in. Approve the sign-in in the Steam Mobile app if Steam asks.';
      } else if (event == 'guard_required') {
        final type = _aureliaText(raw['type']) ?? '';
        guardType.value = type;
        if (type == 'device_confirmation') {
          status.value = 'Approve the sign-in in the Steam Mobile app.';
        } else if (type == 'email') {
          status.value = 'Enter the Steam Guard code sent to your email.';
        } else if (type == 'device') {
          status.value = 'Enter the Steam Guard code from your authenticator.';
        } else {
          status.value = 'Enter your Steam Guard code.';
        }
      }
    } catch (_) {}
  }

  Future<void> submitGuardCode(String code) async {
    final trimmed = code.trim();
    final process = _process;
    if (trimmed.isEmpty || process == null) return;
    guardType.value = null;
    status.value = 'Checking the Steam Guard code…';
    try {
      process.stdin.writeln(trimmed);
      await process.stdin.flush();
    } catch (_) {}
  }

  void cancel() {
    if (_finished || _cancelled) return;
    _cancelled = true;
    final process = _process;
    if (process == null) return;
    if (_passwordLogin) {
      process.kill();
      return;
    }
    try {
      process.stdin.writeln('cancel');
      unawaited(process.stdin.flush().catchError((_) {}));
    } catch (_) {}
    Future<void>.delayed(const Duration(milliseconds: 700), () {
      if (!_finished) process.kill();
    });
  }

  void dispose() {
    _disposed = true;
    if (!_finished) cancel();
    qrUrl.dispose();
    guardType.dispose();
    status.dispose();
  }
}
