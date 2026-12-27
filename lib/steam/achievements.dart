part of '../steam.dart';

class SteamAchievementData {
  const SteamAchievementData({
    this.unlocked,
    this.total,
    this.items = const [],
  });

  final int? unlocked;
  final int? total;
  final List<GameAchievement> items;
}

String? _achievementDate(dynamic value) {
  final seconds = _asInt(value);
  if (seconds == null || seconds <= 0) return null;
  final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

SteamAchievementData? parseSteamAchievements(int appid, String html) {
  const marker = 'id="valve-ssr-data"';
  final start = html.indexOf(marker);
  if (start < 0) return null;
  final gt = html.indexOf('>', start);
  if (gt < 0) return null;
  final jsonStart = gt + 1;
  final jsonEndRel = html.indexOf('</script>', jsonStart);
  if (jsonEndRel < 0) return null;
  dynamic root;
  try {
    root = jsonDecode(html.substring(jsonStart, jsonEndRel).trim());
  } catch (_) {
    return null;
  }
  final rootMap = _asMap(root);
  final renderContext = _asMap(rootMap['renderContext']);
  final queryDataRaw = renderContext['queryData'];
  if (queryDataRaw is! String) return null;
  dynamic queryData;
  try {
    queryData = jsonDecode(queryDataRaw);
  } catch (_) {
    return null;
  }
  final queries = _asList(_asMap(queryData)['queries']);
  if (queries == null) return null;
  final schema = <String, Map<String, dynamic>>{};
  final schemaOrder = <String>[];
  final unlockedByKey = <String, ({bool unlocked, int? time})>{};
  var hasUserData = false;
  for (final query in queries) {
    final queryMap = _asMap(query);
    final key = _asList(queryMap['queryKey']);
    if (key == null ||
        key.length < 3 ||
        key[0] != 'achievements') {
      continue;
    }
    final state = _asMap(queryMap['state']);
    final data = _asMap(state['data']);
    final kind = key[2];
    if (kind == 'schema_v2') {
      final groups = _asList(data['groups']);
      if (groups == null) continue;
      for (final rawGroup in groups) {
        final items = _asList(_asMap(rawGroup)['achievements']);
        if (items == null) continue;
        for (final rawItem in items) {
          final item = Map<String, dynamic>.from(_asMap(rawItem));
          final internalKey = valueText(item['internal_key']);
          final apiName = valueText(item['api_name']);
          final id = internalKey ?? apiName;
          if (id == null || id.isEmpty) continue;
          schema[id] = item;
          schemaOrder.add(id);
        }
      }
    } else if (kind == 'user_achievements') {
      if (!data.containsKey('achievements')) continue;
      hasUserData = true;
      final raw = data['achievements'];
      if (raw is Map) {
        for (final entry in raw.entries) {
          final keyName = entry.key.toString();
          final value = entry.value;
          if (value is Map) {
            final fields = Map<String, dynamic>.from(value);
            final unlocked = fields['unlocked'] == true ||
                fields['achieved'] == true;
            final internalKey =
                valueText(fields['internal_key']) ??
                valueText(fields['api_name']) ??
                keyName;
            unlockedByKey[internalKey] = (
              unlocked: unlocked,
              time: _asInt(fields['unlock_time']) ??
                  _asInt(fields['unlocktime']),
            );
          } else if (value == true || (value is num && value > 0)) {
            unlockedByKey[keyName] = (unlocked: true, time: null);
          }
        }
      } else if (raw is List) {
        for (final value in raw) {
          if (value is! Map) continue;
          final fields = Map<String, dynamic>.from(value);
          final unlocked = fields['unlocked'] == true ||
              fields['achieved'] == true ||
              ((_asInt(fields['unlocktime']) ?? 0) > 0);
          final id = valueText(fields['internal_key']) ??
              valueText(fields['api_name']) ??
              valueText(fields['name']);
          if (id != null) {
            unlockedByKey[id] = (
              unlocked: unlocked,
              time: _asInt(fields['unlock_time']) ??
                  _asInt(fields['unlocktime']),
            );
          }
        }
      }
    }
  }
  if (!hasUserData || schema.isEmpty) return null;
  final items = <GameAchievement>[];
  var count = 0;
  for (final id in schemaOrder) {
    final item = schema[id]!;
    final internalKey = valueText(item['internal_key']) ?? id;
    final apiName = valueText(item['api_name']) ?? internalKey;
    final user = unlockedByKey[internalKey] ?? unlockedByKey[apiName];
    final unlocked = user?.unlocked ?? false;
    if (unlocked) count++;
    final hidden = item['hidden'] == true;
    final title = valueText(item['name']) ??
        valueText(item['display_name']) ??
        'Achievement';
    var description = cleanDescription(valueText(item['description']) ?? '');
    if (hidden && !unlocked && description.isEmpty) {
      description = 'Hidden achievement';
    }
    final iconFile = unlocked
        ? valueText(item['icon_achieved'])
        : valueText(item['icon_unachieved']);
    items.add(GameAchievement(
      id: apiName,
      title: title,
      description: description,
      icon: iconFile == null || iconFile.isEmpty
          ? null
          : '$steamAchievementIcons/$appid/$iconFile',
      unlocked: unlocked,
      unlockedAt: _achievementDate(user?.time),
      hidden: hidden,
      store: 'Steam',
    ));
  }
  final unlocked = hasUserData ? count : null;
  return SteamAchievementData(
    unlocked: unlocked,
    total: items.length,
    items: items,
  );
}

int? parseUnlockedAchievements(String html) {
  return parseSteamAchievements(0, html)?.unlocked;
}

Future<SteamAchievementData?> fetchSteamAchievements(
  int appid,
  String id,
  String cookie,
) async {
  if (id.isEmpty || cookie.isEmpty) return null;
  try {
    final body = await _httpGet(
      'https://steamcommunity.com/profiles/$id/achievements/$appid?l=english',
      timeout: const Duration(seconds: 10),
      headers: {'Cookie': 'steamLoginSecure=$cookie'},
    );
    return parseSteamAchievements(appid, body);
  } catch (_) {
    return null;
  }
}

Future<(String, String)?> fetchProfileXml(String id, String cookie) async {
  try {
    final xml = await _httpGet(
      'https://steamcommunity.com/profiles/$id/?xml=1',
      timeout: const Duration(seconds: 8),
      headers: {'Cookie': 'steamLoginSecure=$cookie'},
    );
    final name = tagValue(xml, 'steamID');
    if (name == null || name.isEmpty) return null;
    final avatar = tagValue(xml, 'avatarFull') ?? '';
    return (name, avatar);
  } catch (_) {
    return null;
  }
}

