part of '../steam.dart';

String? _englishText(dynamic value) =>
    _nonEmpty(value is Map ? value['english'] : value);

/// Joins the achievements a game defines with the ones the player has, both as
/// Steam's client keeps them in `appcache/stats`.
List<SteamOverlayAchievement> parseLocalAchievements(
  int appid,
  Map<String, dynamic> schema,
  Map<String, dynamic> user,
) {
  final stats = _asMap(_asMap(schema['$appid'])['stats']);
  final values = _asMap(user['cache']);
  final ids = <String, String>{
    for (final entry in stats.entries)
      if (_asMap(entry.value) case {'name': final String name}) name: entry.key,
  };

  num statValue(String? name) {
    final id = ids[name];
    if (id == null) return 0;
    final raw = _asInt(_asMap(values[id])['data']) ?? 0;
    if (_asMap(stats[id])['type'] != 'FLOAT') return raw;
    return (ByteData(4)..setInt32(0, raw)).getFloat32(0);
  }

  final result = <SteamOverlayAchievement>[];
  for (final stat in stats.entries) {
    final bits = _asMap(_asMap(stat.value)['bits']);
    final own = _asMap(values[stat.key]);
    final mask = _asInt(own['data']) ?? 0;
    final times = _asMap(own['AchievementTimes']);
    for (final entry in bits.entries) {
      final bit = int.tryParse(entry.key);
      final item = _asMap(entry.value);
      final display = _asMap(item['display']);
      final title = _englishText(display['name']);
      if (bit == null || bit < 0 || bit > 31 || title == null) continue;
      final unlockedAt = _asInt(times['$bit']) ?? 0;
      final unlocked = unlockedAt > 0 || mask & (1 << bit) != 0;
      final hidden = '${display['hidden']}' == '1' && !unlocked;
      final progress = _asMap(item['progress']);
      final goal = num.tryParse('${progress['max_val']}') ?? 0;
      final done = _asMap(progress['value'])['operation'] == 'statvalue'
          ? statValue('${_asMap(progress['value'])['operand1']}')
          : 0;
      final icon = _nonEmpty(display[unlocked ? 'icon' : 'icon_gray']);
      result.add(
        SteamOverlayAchievement(
          id: _nonEmpty(item['name']) ?? '',
          title: title,
          description: hidden
              ? 'Hidden achievement'
              : _englishText(display['desc']) ?? '',
          unlocked: unlocked,
          unlockedAt: unlockedAt,
          hidden: hidden,
          icon: icon == null ? '' : '$steamAchievementIcons/$appid/$icon',
          progress: goal > 1 ? done.floor() : 0,
          goal: goal > 1 ? goal.floor() : 0,
        ),
      );
    }
  }
  return result;
}

File _localStatsFile(String root, String accountId, int appid) =>
    File('$root/appcache/stats/UserGameStats_${accountId}_$appid.bin');

List<SteamOverlayAchievement> readLocalAchievements(
  String root,
  String accountId,
  int appid,
) {
  Map<String, dynamic> read(File file) =>
      _BinaryVdf(file.readAsBytesSync(), 0).object();
  try {
    return parseLocalAchievements(
      appid,
      read(File('$root/appcache/stats/UserGameStatsSchema_$appid.bin')),
      read(_localStatsFile(root, accountId, appid)),
    );
  } catch (_) {
    // Missing, or Steam is writing it right now.
    return const [];
  }
}

/// Steam's file can be older than what Tintcade already knows, so an
/// achievement counts as unlocked when either says so.
List<SteamOverlayAchievement> mergeAchievements(
  List<SteamOverlayAchievement> local,
  List<SteamOverlayAchievement> known,
) {
  if (local.isEmpty) return known;
  final unlocked = {
    for (final item in known)
      if (item.unlocked) item.title,
  };
  return [
    for (final item in local)
      !item.unlocked && unlocked.contains(item.title)
          ? item.copyWith(unlocked: true)
          : item,
  ];
}

/// How many players have each achievement, in percent, by its internal name.
Map<String, double> parseAchievementRates(String body) {
  final list = _asList(
    _asMap(_asMap(jsonDecode(body))['achievementpercentages'])['achievements'],
  );
  final rates = <String, double>{};
  for (final item in (list ?? const []).map(_asMap)) {
    final name = _nonEmpty(item['name']);
    // Steam sends these as text or as numbers.
    final rate = double.tryParse('${item['percent']}');
    if (name != null && rate != null) rates[name] = rate;
  }
  return rates;
}

/// The locked achievement the player is closest to.
SteamOverlayAchievement? nextAchievement(List<SteamOverlayAchievement> items) {
  SteamOverlayAchievement? best;
  double share(SteamOverlayAchievement item) =>
      item.goal > 0 ? item.progress / item.goal : 0;
  for (final item in items) {
    if (item.unlocked || item.hidden) continue;
    if (best == null || share(item) > share(best)) best = item;
  }
  return best;
}

typedef OverlayScreenshot = ({String path, String thumbnail, int created});

/// Lists the screenshots Steam recorded for a game, newest first.
List<OverlayScreenshot> parseSteamScreenshots(
  String text,
  int appid,
  String folder,
) {
  final shots = _asMap(_asMap(parseSteamVdf(text)['screenshots'])['$appid']);
  final result = <OverlayScreenshot>[];
  for (final value in shots.values) {
    final item = _asMap(value);
    final file = _nonEmpty(item['filename']);
    if (file == null || file.startsWith('/') || file.split('/').contains('..')) {
      continue;
    }
    final thumbnail = _nonEmpty(item['thumbnail']);
    result.add((
      path: '$folder/$file',
      thumbnail: thumbnail == null || thumbnail.split('/').contains('..')
          ? '$folder/$file'
          : '$folder/$thumbnail',
      created: int.tryParse('${item['creation']}') ?? 0,
    ));
  }
  return result..sort((a, b) => b.created.compareTo(a.created));
}

List<OverlayScreenshot> readSteamScreenshots(
  String root,
  String accountId,
  int appid,
) {
  final folder = '$root/userdata/$accountId/760';
  try {
    return parseSteamScreenshots(
      File('$folder/screenshots.vdf').readAsStringSync(),
      appid,
      '$folder/remote',
    ).where((shot) => File(shot.path).existsSync()).take(60).toList();
  } on Exception {
    return const [];
  }
}

/// The Workshop items this account subscribed to, newest first.
List<String> parseSteamSubscriptions(String text) {
  final files = _asMap(parseSteamVdf(text)['subscribedfiles']);
  final items = files.values.whereType<Map>().toList()
    ..sort(
      (a, b) => (int.tryParse('${b['time_subscribed']}') ?? 0).compareTo(
        int.tryParse('${a['time_subscribed']}') ?? 0,
      ),
    );
  return [
    for (final item in items)
      if (RegExp(r'^\d+$').hasMatch('${item['publishedfileid']}'))
        '${item['publishedfileid']}',
  ];
}

/// Notes written in Steam's own overlay. Tintcade only shows them: Steam keeps
/// this file in sync with its cloud.
List<({String title, String text})> parseSteamNotes(String text) {
  final notes = _asList(_asMap(jsonDecode(text))['notes']) ?? const [];
  return [
    for (final value in notes)
      if (_nonEmpty(_asMap(value)['content']) case final content?)
        (
          title: _nonEmpty(_asMap(value)['title']) ?? 'Steam note',
          text: parseOverlayBlocks(steamBbCodeToHtml(content))
              .where((block) => block.type != 'img')
              .map((block) => block.type == 'li' ? '• ${block.text}' : block.text)
              .join('\n'),
        ),
  ];
}

String overlayDuration(int minutes) {
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '$rest min';
  return rest == 0 ? '$hours h' : '$hours h $rest min';
}

String overlayLastSession(int seconds, DateTime now) {
  final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final days = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(date.year, date.month, date.day))
      .inDays;
  if (days <= 0) return 'Last session today';
  if (days == 1) return 'Last session yesterday';
  if (days < 30) return 'Last session $days days ago';
  final months = days ~/ 30;
  if (months < 12) {
    return 'Last session $months ${months == 1 ? 'month' : 'months'} ago';
  }
  final years = days ~/ 365 < 1 ? 1 : days ~/ 365;
  return 'Last session $years ${years == 1 ? 'year' : 'years'} ago';
}

/// What the overlay remembers between games, and its notes for each game.
class OverlayStore {
  OverlayStore([Directory? directory])
    : _directory = directory ?? configDir();

  final Directory _directory;

  File get _settings => File('${_directory.path}/overlay.json');

  /// The first note of a game has no [id].
  File _note(int appid, [String id = '']) => File(
    '${_directory.path}/overlay-notes/$appid${id.isEmpty ? '' : '-$id'}.md',
  );

  Map<String, dynamic> readState() {
    try {
      return _asMap(jsonDecode(_settings.readAsStringSync()));
    } on Exception {
      return {};
    }
  }

  /// False when it could not be saved.
  Future<bool> writeState(Map<String, dynamic> state) =>
      _write(_settings, jsonEncode(state));

  /// Every note of a game, the one changed last first.
  List<({String id, String text})> readNotes(int appid) {
    final name = RegExp('^$appid(?:-(\\d+))?\\.md\$');
    final notes = <({String id, String text, DateTime changed})>[];
    try {
      for (final file in _note(appid).parent.listSync().whereType<File>()) {
        final match = name.firstMatch(file.uri.pathSegments.last);
        if (match == null) continue;
        notes.add((
          id: match[1] ?? '',
          text: file.readAsStringSync(),
          changed: file.lastModifiedSync(),
        ));
      }
    } on Exception {
      // There are none yet, or one of them cannot be read.
    }
    notes.sort((a, b) => b.changed.compareTo(a.changed));
    return [for (final note in notes) (id: note.id, text: note.text)];
  }

  /// Deletes the note when there is nothing left in it.
  /// False when it could not be saved.
  Future<bool> writeNote(int appid, String text, {String id = ''}) {
    if (id.isNotEmpty && !RegExp(r'^\d+$').hasMatch(id)) return _pending;
    final file = _note(appid, id);
    if (text.isNotEmpty) return _write(file, text);
    return _pending = _pending.then((_) async {
      try {
        if (await file.exists()) await file.delete();
        return true;
      } on Exception catch (error) {
        logOverlay('could not delete ${file.uri.pathSegments.last}: $error');
        return false;
      }
    });
  }

  Future<bool> _pending = Future.value(true);

  /// Writes one after the other, so an older save cannot overtake a newer one.
  Future<bool> _write(File file, String text) {
    return _pending = _pending.then((_) async {
      try {
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(text, flush: true);
        await temporary.rename(file.path);
        return true;
      } on Exception catch (error) {
        logOverlay('could not save ${file.uri.pathSegments.last}: $error');
        return false;
      }
    });
  }

  Future<void> flush() => _pending;
}
