part of '../epic.dart';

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
