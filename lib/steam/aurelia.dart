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
  required Directory configDir,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final binary = await integratedSteam.ensureBinary();
  final result = await Process.run(
    binary,
    [...args, '--json'],
    environment: {
      'AURELIA_CONFIG_DIR': configDir.path,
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
