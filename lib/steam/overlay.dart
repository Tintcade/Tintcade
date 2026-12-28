part of '../steam.dart';

/// A request made by a game through the Steamworks overlay API.
enum SteamOverlayRequestKind {
  overlay,
  user,
  webPage,
  store,
  invite,
  remotePlay,
}

class SteamOverlayRequest {
  const SteamOverlayRequest({required this.kind, this.dialog, this.target});

  final SteamOverlayRequestKind kind;
  final String? dialog;
  final String? target;

  bool get isProfileLike =>
      kind == SteamOverlayRequestKind.user ||
      kind == SteamOverlayRequestKind.overlay ||
      (target != null && target!.isNotEmpty);

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    if (dialog != null) 'dialog': dialog,
    if (target != null) 'target': target,
  };
}

final _overlayTracePattern = RegExp(
  r':trace:steamclient:winISteamFriends_SteamFriends[0-9]+_'
  r'ActivateGameOverlay(ToUser|ToWebPage|ToStore|InviteDialog|'
  r'InviteDialogConnectString|RemotePlayTogetherInviteDialog)?(?:\s|$)',
);

/// Parses one line of Steam's steamclient trace output.
///
/// Proton's trace output only names the Steamworks call. The dialog name and
/// Steam ID are recovered from Steam's webhelper history after the call.
SteamOverlayRequest? parseSteamOverlayRequest(String line) {
  if (!line.contains(':trace:steamclient:')) return null;
  final match = _overlayTracePattern.firstMatch(line);
  if (match == null) return null;
  switch (match.group(1)) {
    case 'ToUser':
      return const SteamOverlayRequest(kind: SteamOverlayRequestKind.user);
    case 'ToWebPage':
      return const SteamOverlayRequest(kind: SteamOverlayRequestKind.webPage);
    case 'ToStore':
      return const SteamOverlayRequest(kind: SteamOverlayRequestKind.store);
    case 'InviteDialog':
    case 'InviteDialogConnectString':
      return const SteamOverlayRequest(kind: SteamOverlayRequestKind.invite);
    case 'RemotePlayTogetherInviteDialog':
      return const SteamOverlayRequest(
        kind: SteamOverlayRequestKind.remotePlay,
      );
    case null:
      return const SteamOverlayRequest(kind: SteamOverlayRequestKind.overlay);
  }
  return null;
}

class SteamOverlayFriend {
  const SteamOverlayFriend({
    required this.id,
    required this.name,
    this.avatar = '',
    this.status = '',
    this.group = false,
  });

  final String id;
  final String name;
  final String avatar;
  final String status;
  final bool group;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'avatar': avatar,
    'status': status,
    'group': group,
  };
}

class SteamOverlayProfile {
  const SteamOverlayProfile({
    required this.id,
    required this.name,
    this.avatar = '',
    this.status = '',
    this.summary = '',
    this.url = '',
  });

  final String id;
  final String name;
  final String avatar;
  final String status;
  final String summary;
  final String url;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'avatar': avatar,
    'status': status,
    'summary': summary,
    'url': url,
  };

  SteamOverlayProfile copyWith({
    String? id,
    String? name,
    String? avatar,
    String? status,
    String? summary,
    String? url,
  }) {
    return SteamOverlayProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      avatar: avatar ?? this.avatar,
      status: status ?? this.status,
      summary: summary ?? this.summary,
      url: url ?? this.url,
    );
  }
}

class SteamOverlayAchievement {
  const SteamOverlayAchievement({
    required this.title,
    this.description = '',
    this.unlocked = false,
    this.icon = '',
  });

  final String title;
  final String description;
  final bool unlocked;
  final String icon;

  Map<String, dynamic> toJson() => {
    'title': title,
    'description': description,
    'unlocked': unlocked,
    'icon': icon,
  };
}

class SteamOverlayGameInfo {
  const SteamOverlayGameInfo({
    required this.appid,
    required this.name,
    this.playtime = '',
    this.achievementsUnlocked = -1,
    this.achievementsTotal = 0,
    this.achievements = const [],
  });

  final int appid;
  final String name;
  final String playtime;
  final int achievementsUnlocked;
  final int achievementsTotal;
  final List<SteamOverlayAchievement> achievements;

  Map<String, dynamic> toJson() => {
    'appid': appid,
    'name': name,
    'playtime': playtime,
    'achUnlocked': achievementsUnlocked,
    'achTotal': achievementsTotal,
    'achievements': [for (final item in achievements) item.toJson()],
  };
}

class SteamOverlaySnapshot {
  const SteamOverlaySnapshot({
    required this.game,
    required this.user,
    required this.friends,
    required this.groups,
    required this.shortcut,
    required this.social,
  });

  final SteamOverlayGameInfo game;
  final SteamOverlayProfile user;
  final List<SteamOverlayFriend> friends;
  final List<SteamOverlayFriend> groups;
  final String shortcut;
  final SteamLocalSocial social;

  Map<String, dynamic> toJson() => {
    'appid': game.appid,
    'game': game.toJson(),
    'user': user.toJson(),
    'friends': [
      for (final friend in [...friends, ...groups]) friend.toJson(),
    ],
    'shortcut': shortcut,
  };
}

class SteamLocalSocial {
  const SteamLocalSocial({
    required this.user,
    required this.friends,
    required this.groups,
    this.historyPath = '',
  });

  final SteamOverlayProfile user;
  final List<SteamOverlayFriend> friends;
  final List<SteamOverlayFriend> groups;
  final String historyPath;

  SteamOverlayFriend? find(String id) {
    for (final friend in [...friends, ...groups]) {
      if (friend.id == id) return friend;
    }
    return null;
  }
}

/// Small text VDF parser for Steam's local configuration files.
Map<String, dynamic> parseSteamVdf(String text) {
  final tokens = <String>[];
  for (final line in const LineSplitter().convert(text)) {
    for (final token in _vdfTokens(line)) {
      tokens.add(token.value);
    }
  }
  var index = 0;
  Map<String, dynamic> parseBlock() {
    final map = <String, dynamic>{};
    while (index < tokens.length) {
      final key = tokens[index++];
      if (key == '}') break;
      if (key == '{' || index >= tokens.length) continue;
      final value = tokens[index++];
      if (value == '{') {
        map[key] = parseBlock();
      } else {
        map[key] = value;
      }
    }
    return map;
  }

  return parseBlock();
}

const _steamId64Base = 76561197960265728;

String? steamId64FromAccountId(String accountId) {
  final value = BigInt.tryParse(accountId);
  final base = BigInt.from(_steamId64Base);
  if (value == null || value <= BigInt.zero || value >= (BigInt.one << 32)) {
    return null;
  }
  return (base + value).toString();
}

String? steamAccountIdFromId64(String id) {
  final value = BigInt.tryParse(id);
  final base = BigInt.from(_steamId64Base);
  if (value == null || value < base || value >= base + (BigInt.one << 32)) {
    return null;
  }
  return (value - base).toString();
}

String steamAvatarUrl(String hash, {String size = 'medium'}) {
  final clean = hash.trim();
  if (!isSteamAssetHash(clean)) return '';
  return 'https://avatars.steamstatic.com/${clean}_$size.jpg';
}

String? _nonEmpty(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}

/// Reads the active Steam account and cached friends list from a Steam root.
///
/// Steam keeps the friends roster in `userdata/<account>/config/localconfig.vdf`
/// and the currently selected account in `config/loginusers.vdf`, so no
/// network request or Steam API login is required to populate the overlay.
SteamLocalSocial readSteamLocalSocial(String root) {
  Map<String, dynamic>? users;
  try {
    final file = File('$root/config/loginusers.vdf');
    if (file.existsSync()) {
      final parsed = parseSteamVdf(file.readAsStringSync());
      final raw = parsed['users'];
      if (raw is Map) users = Map<String, dynamic>.from(raw);
    }
  } catch (_) {}

  String? activeId;
  String? activeAccountId;
  String? activeName;
  if (users != null) {
    var bestTimestamp = -1;
    for (final entry in users.entries) {
      final id = entry.key;
      final map = entry.value is Map
          ? Map<String, dynamic>.from(entry.value as Map)
          : <String, dynamic>{};
      final accountId = steamAccountIdFromId64(id);
      if (accountId == null) continue;
      final timestamp =
          int.tryParse(_nonEmpty(map['timestamp'] ?? map['Timestamp']) ?? '') ??
          0;
      final autoLogin = map['AutoLogin'] == '1';
      final userdata = Directory('$root/userdata/$accountId/config');
      final hasLocal = File('${userdata.path}/localconfig.vdf').existsSync();
      final score =
          timestamp + (autoLogin ? 1 : 0) + (hasLocal ? 1000000000000 : 0);
      if (score > bestTimestamp) {
        bestTimestamp = score;
        activeId = id;
        activeAccountId = accountId;
        activeName = _nonEmpty(map['PersonaName']);
      }
    }
  }
  if (activeAccountId == null) {
    try {
      final userdata = Directory('$root/userdata');
      if (userdata.existsSync()) {
        DateTime? best;
        for (final entry in userdata.listSync(followLinks: false)) {
          if (entry is! Directory) continue;
          final accountId = entry.path.split(Platform.pathSeparator).last;
          final parsedId = steamId64FromAccountId(accountId);
          final config = File('${entry.path}/config/localconfig.vdf');
          if (parsedId == null || !config.existsSync()) continue;
          final modified = config.statSync().modified;
          if (best == null || modified.isAfter(best)) {
            best = modified;
            activeId = parsedId;
            activeAccountId = accountId;
          }
        }
      }
    } catch (_) {}
  }

  Map<String, dynamic> friendsBlock = {};
  if (activeAccountId != null) {
    try {
      final file = File(
        '$root/userdata/$activeAccountId/config/localconfig.vdf',
      );
      if (file.existsSync()) {
        final parsed = parseSteamVdf(file.readAsStringSync());
        final store = parsed['UserLocalConfigStore'];
        if (store is Map && store['friends'] is Map) {
          friendsBlock = Map<String, dynamic>.from(store['friends'] as Map);
        }
      }
    } catch (_) {}
  }

  String ownAvatar = '';
  final ownEntry = activeAccountId == null
      ? null
      : friendsBlock[activeAccountId];
  if (ownEntry is Map) {
    ownAvatar = steamAvatarUrl(
      (ownEntry['avatar'] ?? '').toString(),
      size: 'full',
    );
  }
  final personaName = _nonEmpty(friendsBlock['PersonaName']) ?? activeName;
  activeName = personaName ?? activeName;
  if (activeName == null && ownEntry is Map) {
    activeName =
        _nonEmpty(ownEntry['name']) ??
        _nonEmpty(
          ownEntry['NameHistory'] is Map
              ? (ownEntry['NameHistory'] as Map)['0']
              : null,
        );
  }
  if (activeName == null || activeName.isEmpty) activeName = 'Steam';

  final friends = <SteamOverlayFriend>[];
  final groups = <SteamOverlayFriend>[];
  for (final entry in friendsBlock.entries) {
    final key = entry.key;
    if (!RegExp(r'^\d+$').hasMatch(key) || entry.value is! Map) continue;
    if (key == activeAccountId) continue;
    final map = Map<String, dynamic>.from(entry.value as Map);
    var name = _nonEmpty(map['name']);
    if (name == null) {
      final history = map['NameHistory'];
      if (history is Map) name = _nonEmpty(history['0']);
    }
    name ??= _nonEmpty(map['tag']) ?? key;
    final avatar = steamAvatarUrl((map['avatar'] ?? '').toString());
    final isGroup = key.length > 10;
    if (isGroup) {
      groups.add(
        SteamOverlayFriend(id: key, name: name, avatar: avatar, group: true),
      );
      continue;
    }
    final id64 = steamId64FromAccountId(key);
    if (id64 == null) continue;
    friends.add(SteamOverlayFriend(id: id64, name: name, avatar: avatar));
  }
  friends.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  groups.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  var history = '';
  if (activeAccountId != null) {
    final candidate = '$root/config/htmlcache/Default/History';
    if (File(candidate).existsSync()) history = candidate;
  }

  final user = SteamOverlayProfile(
    id: activeId ?? '',
    name: activeName,
    avatar: ownAvatar,
    status: activeId == null ? 'No Steam account found' : 'Steam',
    url: activeId == null ? '' : steamProfileUrl(activeId),
  );
  return SteamLocalSocial(
    user: user,
    friends: friends,
    groups: groups,
    historyPath: history,
  );
}

String steamProfileUrl(String id) {
  final clean = id.trim();
  if (RegExp(r'^\d{17}$').hasMatch(clean)) {
    return 'https://steamcommunity.com/profiles/$clean';
  }
  if (RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(clean)) {
    return 'https://steamcommunity.com/id/$clean';
  }
  return '';
}

String steamGroupUrl(String id) {
  final clean = id.trim();
  if (!RegExp(r'^\d{5,20}$').hasMatch(clean)) return '';
  return 'https://steamcommunity.com/gid/$clean';
}

/// Normalizes a Steam ID, vanity name or community profile URL.
String normalizeSteamProfileTarget(String target) {
  final value = target.trim();
  if (value.isEmpty) return '';
  final profile = RegExp(r'steamcommunity\.com/profiles/(\d{17})')
      .firstMatch(value);
  if (profile != null) return profile.group(1)!;
  final vanity = RegExp(r'steamcommunity\.com/id/([A-Za-z0-9_-]+)')
      .firstMatch(value);
  if (vanity != null) return vanity.group(1)!;
  if (RegExp(r'^\d{17}$').hasMatch(value)) return value;
  final url = Uri.tryParse(value);
  if (url != null && url.hasScheme) return '';
  if (RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(value)) return value;
  return '';
}

/// Steam puts HTML inside its profile XML, e.g. `In-Game<br/>Dota 2`.
String? _plainText(String? html, {String lineBreak = '\n'}) {
  if (html == null) return null;
  final text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '');
  return _nonEmpty(
    xmlUnescape(text)
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join(lineBreak),
  );
}

SteamOverlayProfile? parseSteamProfileXml(String identifier, String xml) {
  final name = _nonEmpty(tagValue(xml, 'steamID'));
  final state =
      _plainText(tagValue(xml, 'stateMessage'), lineBreak: ' · ') ??
      _nonEmpty(tagValue(xml, 'privacyState'));
  final avatar =
      _nonEmpty(tagValue(xml, 'avatarFull')) ??
      _nonEmpty(tagValue(xml, 'avatarMedium')) ??
      '';
  final summary = _plainText(tagValue(xml, 'summary')) ?? '';
  final realName = _nonEmpty(tagValue(xml, 'realname')) ?? '';
  if (name == null && avatar.isEmpty && state == null) return null;
  final id = normalizeSteamProfileTarget(identifier);
  final url = steamProfileUrl(id.isEmpty ? identifier : id);
  return SteamOverlayProfile(
    id: id.isEmpty ? identifier : id,
    name: name ?? (realName.isNotEmpty ? realName : 'Steam profile'),
    avatar: avatar,
    status: state ?? 'Steam',
    summary: [
      if (realName.isNotEmpty) realName,
      if (summary.isNotEmpty) summary,
    ].join('\n'),
    url: url,
  );
}

/// Fetches a public Steam community profile, falling back to cached local data.
Future<SteamOverlayProfile> fetchSteamOverlayProfile(
  String target, {
  SteamOverlayProfile? fallback,
}) async {
  final normalized = normalizeSteamProfileTarget(target);
  if (normalized.isEmpty) {
    return fallback ?? const SteamOverlayProfile(id: '', name: 'Steam profile');
  }
  final url = steamProfileUrl(normalized);
  if (url.isEmpty) {
    return fallback ?? SteamOverlayProfile(id: normalized, name: normalized);
  }
  try {
    final xml = await _httpGet(
      '$url/?xml=1&l=english',
      timeout: const Duration(seconds: 7),
    );
    final parsed = parseSteamProfileXml(normalized, xml);
    if (parsed != null) {
      return parsed.copyWith(
        avatar: parsed.avatar.isNotEmpty
            ? parsed.avatar
            : (fallback?.avatar ?? ''),
        summary: parsed.summary.isNotEmpty
            ? parsed.summary
            : (fallback?.summary ?? ''),
      );
    }
  } catch (_) {}
  if (fallback != null) {
    return fallback.copyWith(
      id: fallback.id.isEmpty ? normalized : fallback.id,
      url: fallback.url.isEmpty ? url : fallback.url,
    );
  }
  return SteamOverlayProfile(
    id: normalized,
    name: normalized,
    url: url,
    status: 'Steam',
  );
}

/// Reads the overlay shortcut configured in Steam's local VDF files.
String resolveSteamOverlayShortcut(String root) {
  var shortcut = '<Shift>Tab';
  try {
    final config = findSteamLocalConfig(root);
    if (config == null) return shortcut;
    final shared = File(
      '${config.parent.parent.path}/7/remote/sharedconfig.vdf',
    );
    final pattern = RegExp(
      r'"InGameOverlayShortcutKey"\s*"([^"]+)"',
      caseSensitive: false,
    );
    String? raw;
    final match = pattern.firstMatch(config.readAsStringSync());
    if (match != null) {
      raw = match.group(1);
    } else if (shared.existsSync()) {
      raw = pattern.firstMatch(shared.readAsStringSync())?.group(1);
    }
    if (raw != null) shortcut = parseSteamShortcut(raw) ?? shortcut;
  } catch (_) {}
  return shortcut;
}

/// Parses the Steam overlay's `InGameOverlayShortcutKey` representation.
String? parseSteamShortcut(String raw) {
  final keys = raw
      .toLowerCase()
      .split('+')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  if (keys.length < 2) return null;
  final key = keys.removeLast();
  const modifiers = {
    'ctrl': 'Control',
    'control': 'Control',
    'shift': 'Shift',
    'alt': 'Alt',
    'super': 'Super',
    'meta': 'Super',
  };
  if (keys.any((part) => !modifiers.containsKey(part))) return null;
  final keyName = key == 'tab'
      ? 'Tab'
      : key.length == 1
      ? key.toUpperCase()
      : key[0].toUpperCase() + key.substring(1);
  return '${keys.map((part) => '<${modifiers[part]}>').join()}$keyName';
}

SteamOverlayGameInfo _overlayGameInfo(
  int appid,
  String root,
  SteamOverlayGameInfo? info,
) {
  if (info != null) return info;
  var name = 'Steam game';
  try {
    final cache = File(steamCacheFile().path);
    if (cache.existsSync()) {
      final raw = jsonDecode(cache.readAsStringSync());
      final games = raw is Map ? raw['games'] : null;
      if (games is List) {
        for (final item in games) {
          if (item is Map && item['appid'] == appid) {
            final candidate = _nonEmpty(item['name']);
            if (candidate != null) {
              name = candidate;
              break;
            }
          }
        }
      }
    }
  } catch (_) {}
  if (name == 'Steam game') {
    for (final installed in scanInstalledSteamGames()) {
      if (installed.appid == appid) {
        name = installed.name;
        break;
      }
    }
  }
  final achievements = <SteamOverlayAchievement>[];
  var unlocked = -1;
  var total = 0;
  try {
    final cache = File(steamCacheFile().path);
    if (cache.existsSync()) {
      final raw = jsonDecode(cache.readAsStringSync());
      final details = raw is Map ? raw['details'] : null;
      if (details is Map && details['$appid'] is Map) {
        final gameDetails = (details['$appid'] as Map)['details'];
        if (gameDetails is Map) {
          final items = gameDetails['achievementItems'];
          if (items is List) {
            for (final item in items.whereType<Map>()) {
              final title = _nonEmpty(item['title']) ?? '';
              if (title.isEmpty) continue;
              final isUnlocked = item['unlocked'] == true;
              if (unlocked < 0) unlocked = 0;
              if (isUnlocked) unlocked++;
              achievements.add(
                SteamOverlayAchievement(
                  title: title,
                  description: _nonEmpty(item['description']) ?? '',
                  unlocked: isUnlocked,
                  icon: _nonEmpty(item['icon']) ?? '',
                ),
              );
            }
            total = achievements.length;
          }
        }
      }
    }
  } catch (_) {}
  return SteamOverlayGameInfo(
    appid: appid,
    name: name,
    achievementsUnlocked: unlocked,
    achievementsTotal: total,
    achievements: achievements,
  );
}

Future<SteamOverlaySnapshot> buildSteamOverlaySnapshot({
  required String root,
  int appid = 0,
  SteamOverlayGameInfo? gameInfo,
  String shortcut = '<Shift>Tab',
}) async {
  final social = readSteamLocalSocial(root);
  final game = _overlayGameInfo(appid, root, gameInfo);
  var shortcutLabel = shortcut
      .replaceAll('<Shift>', 'Shift + ')
      .replaceAll('<Control>', 'Ctrl + ')
      .replaceAll('<Alt>', 'Alt + ')
      .replaceAll('<Super>', 'Super + ');
  if (shortcutLabel.isEmpty) shortcutLabel = 'Shift + Tab';
  return SteamOverlaySnapshot(
    game: game,
    user: social.user,
    friends: social.friends,
    groups: social.groups,
    shortcut: shortcutLabel,
    social: social,
  );
}

void logOverlay(String message) {
  try {
    final file = File(
      '${Platform.environment['HOME'] ?? '/tmp'}/.cache/tintcade/overlay.log',
    );
    file.parent.createSync(recursive: true);
    if (file.existsSync() && file.lengthSync() > 256 * 1024) {
      file.writeAsStringSync('');
    }
    file.writeAsStringSync(
      '${DateTime.now().toIso8601String()} $message\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}

/// Owns the `tintcade-game-overlay` helper while a Steam game is running.
class SteamOverlaySession {
  SteamOverlaySession._(this._process, this._snapshot);

  final Process _process;
  final SteamOverlaySnapshot _snapshot;
  StreamSubscription<SteamOverlayRequest>? _requests;
  StreamSubscription<String>? _stdout;
  StreamSubscription<String>? _stderr;
  final Set<String> _pendingProfileRequests = {};
  final Completer<void> _closed = Completer<void>();
  bool _closing = false;
  bool _opened = false;

  SteamOverlaySnapshot get snapshot => _snapshot;

  static Future<SteamOverlaySession?> start({
    required int appid,
    required String root,
    String? shortcut,
    SteamOverlayGameInfo? gameInfo,
  }) async {
    if (!Platform.isLinux) return null;
    final display = Platform.environment['DISPLAY'];
    if (display == null || display.isEmpty) return null;
    final bundle = File(Platform.resolvedExecutable).parent.path;
    final executable = '$bundle/libexec/tintcade-game-overlay';
    if (!File(executable).existsSync()) return null;
    final social = readSteamLocalSocial(root);
    final resolvedShortcut = shortcut ?? resolveSteamOverlayShortcut(root);
    final snapshot = await buildSteamOverlaySnapshot(
      root: root,
      appid: appid,
      gameInfo: gameInfo,
      shortcut: resolvedShortcut,
    );
    try {
      final process = await Process.start(
        executable,
        [
          '$appid',
          resolvedShortcut,
          if (social.historyPath.isNotEmpty) social.historyPath,
        ],
        environment: const {'GDK_BACKEND': 'x11'},
      );
      final session = SteamOverlaySession._(process, snapshot);
      session._listen();
      session._send({'type': 'init', 'snapshot': snapshot.toJson()});
      return session;
    } catch (error) {
      logOverlay('could not start overlay: $error');
      return null;
    }
  }

  void _listen() {
    // Writing to a helper that already exited fails asynchronously.
    unawaited(_process.stdin.done.then<void>((_) {}, onError: (_) {}));
    _stdout = _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_onOverlayLine, onError: (_) {}, onDone: _markClosed);
    _stderr = _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          if (line.trim().isNotEmpty) logOverlay('overlay: $line');
        }, onError: (_) {});
    unawaited(_process.exitCode.then((_) => _markClosed()));
  }

  void _markClosed() {
    if (!_closed.isCompleted) _closed.complete();
  }

  void _send(Map<String, dynamic> message) {
    if (_closing) return;
    try {
      _process.stdin.writeln(jsonEncode(message));
    } catch (error) {
      logOverlay('could not write to overlay: $error');
    }
  }

  void _onOverlayLine(String line) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) {
      if (trimmed.isNotEmpty) logOverlay('overlay: $trimmed');
      return;
    }
    dynamic raw;
    try {
      raw = jsonDecode(trimmed);
    } catch (_) {
      return;
    }
    if (raw is! Map) return;
    final type = raw['type'];
    if (type == 'action') {
      final action = raw['action'];
      if (action == 'request_profile') {
        final id = raw['id']?.toString() ?? '';
        if (id.isNotEmpty) unawaited(_sendProfile(id));
      } else if (action == 'open_url') {
        final url = raw['url']?.toString() ?? '';
        if (url.isNotEmpty) unawaited(_openUrl(url));
      } else if (action == 'closed') {
        _opened = false;
      } else if (action == 'opened') {
        _opened = true;
      }
    } else if (type == 'log') {
      final message = raw['message']?.toString() ?? '';
      if (message.isNotEmpty) logOverlay('overlay: $message');
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      _send({'type': 'toast', 'message': 'Invalid link.'});
      return;
    }
    final opened = await openExternalUrl(uri.toString());
    _send({
      'type': 'toast',
      'message': opened
          ? 'Opened in your browser.'
          : 'Could not open the link.',
    });
  }

  SteamOverlayProfile? _fallbackProfile(String id) {
    final local = _snapshot.social.find(id);
    if (local != null) {
      return SteamOverlayProfile(
        id: local.id,
        name: local.name,
        avatar: local.avatar,
        url: local.group ? steamGroupUrl(local.id) : steamProfileUrl(local.id),
        status: local.group ? 'Steam group' : 'Steam friend',
      );
    }
    if (_snapshot.user.id == id) return _snapshot.user;
    return null;
  }

  Future<void> _sendProfile(String id) async {
    if (_pendingProfileRequests.contains(id)) return;
    _pendingProfileRequests.add(id);
    try {
      final local = _snapshot.social.find(id);
      final fallback = _fallbackProfile(id);
      // Steam groups are not exposed through the profile XML endpoint; their
      // cached name/avatar and community group URL are all the UI needs.
      if (local != null && local.group && fallback != null) {
        _send({'type': 'profile', 'id': id, 'profile': fallback.toJson()});
        return;
      }
      final profile = await fetchSteamOverlayProfile(id, fallback: fallback);
      _send({'type': 'profile', 'id': id, 'profile': profile.toJson()});
    } catch (error) {
      _send({
        'type': 'profile',
        'id': id,
        'error': errorText(error),
        'profile': _fallbackProfile(id)?.toJson(),
      });
    } finally {
      _pendingProfileRequests.remove(id);
    }
  }

  String _viewFor(SteamOverlayRequest request) {
    switch (request.kind) {
      case SteamOverlayRequestKind.user:
        return 'friends';
      case SteamOverlayRequestKind.overlay:
        return 'home';
      case SteamOverlayRequestKind.webPage:
      case SteamOverlayRequestKind.store:
      case SteamOverlayRequestKind.invite:
      case SteamOverlayRequestKind.remotePlay:
        return 'home';
    }
  }

  void _dispatch(SteamOverlayRequest request) {
    _send({
      'type': 'command',
      'command': 'open',
      'view': _viewFor(request),
      'request': request.kind.name,
      if (request.dialog != null) 'dialog': request.dialog,
      if (request.target != null) 'target': request.target,
    });
  }

  /// Starts forwarding overlay requests and stops when the game exits.
  Future<void> run(Future<void> gameExited) async {
    if (_closing) return;
    for (final request in steamClient.takePendingOverlayRequests()) {
      _dispatch(request);
    }
    _requests = steamClient.overlayEvents.listen(_dispatch);
    await Future.any<void>([
      gameExited,
      _closed.future,
      _process.exitCode.then<void>((_) {}),
    ]);
    await close();
  }

  Future<void> close() async {
    if (_closing) return;
    _send({'type': 'quit'});
    _closing = true;
    await _requests?.cancel();
    _requests = null;
    try {
      await _process.stdin.close();
    } catch (_) {}
    try {
      await _process.exitCode.timeout(const Duration(milliseconds: 900));
    } catch (_) {
      _process.kill(ProcessSignal.sigterm);
      try {
        await _process.exitCode.timeout(const Duration(milliseconds: 400));
      } catch (_) {
        _process.kill(ProcessSignal.sigkill);
      }
    }
    await _stdout?.cancel();
    await _stderr?.cancel();
    _stdout = null;
    _stderr = null;
    _markClosed();
    logOverlay('overlay closed (opened=$_opened)');
  }
}
