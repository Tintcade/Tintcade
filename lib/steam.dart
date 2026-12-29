import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show max;
import 'dart:typed_data' show ByteData, BytesBuilder, Endian, Uint8List;

import 'package:flutter/foundation.dart' show ValueNotifier, listEquals;

import 'achievements.dart';
import 'config.dart';
import 'game_mode.dart';
import 'game_process.dart';
import 'paths.dart';
import 'notifications/center.dart' show notificationAge;
import 'platform.dart' show PlatformExceptionText, errorText, openExternalUrl;
import 'steam/installer.dart';
import 'steam/steam_ui.dart';

part 'steam/text.dart';
part 'steam/store_match.dart';
part 'steam/parse_games.dart';
part 'steam/http.dart';
part 'steam/local_accounts.dart';
part 'steam/local_library.dart';
part 'steam/local_stats.dart';
part 'steam/logos.dart';
part 'steam/installed.dart';
part 'steam/chat.dart';
part 'steam/cleanup.dart';
part 'steam/steam_client_installer.dart';
part 'steam/steam_client.dart';
part 'steam/no_browser.dart';
part 'steam/shortcuts.dart';
part 'steam/steam_session.dart';
part 'steam/settings.dart';
part 'steam/integrated.dart';
part 'steam/aurelia.dart';
part 'steam/details.dart';
part 'steam/achievements.dart';
part 'steam/cache.dart';
part 'steam/accounts.dart';
part 'steam/overlay.dart';
part 'steam/people.dart';
part 'steam/service.dart';
part 'steam/overlay_data.dart';
part 'steam/overlay_web.dart';
part 'steam/wallet.dart';

const steamAchievementIcons =
    'https://shared.akamai.steamstatic.com/community_assets/images/apps';
const steamCdn =
    'https://shared.akamai.steamstatic.com/store_item_assets/steam/apps';
const steamFastly =
    'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps';
const steamIcons =
    'https://media.steampowered.com/steamcommunity/public/images/apps';
const steamcmdApi = 'https://api.steamcmd.net/v1/info';
const cacheVersion = 2;
const detailsMaxAge = Duration(hours: 24);

class SteamAccount {
  const SteamAccount({required this.id, required this.name, required this.avatar});
  final String id;
  final String name;
  final String avatar;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'avatar': avatar};
}

class SteamGame {
  SteamGame({
    required this.appid,
    required this.name,
    required this.playtimeMinutes,
    required this.cover,
    required this.wide,
    this.icon,
    this.lastPlayedAt,
    this.installed = false,
    this.installPath,
  });

  final int appid;
  String name;
  int playtimeMinutes;
  final String cover;
  final String wide;
  String? icon;
  int? lastPlayedAt;
  bool installed;
  String? installPath;

  Map<String, dynamic> toJson() => {
        'appid': appid,
        'name': name,
        'playtimeMinutes': playtimeMinutes,
        'cover': cover,
        'wide': wide,
        'icon': icon,
        'lastPlayedAt': lastPlayedAt,
        'installed': installed,
        'installPath': installPath,
      };

  factory SteamGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return SteamGame(
      appid: _asInt(map['appid']) ?? 0,
      name: map['name'] is String ? map['name'] as String : '',
      playtimeMinutes: _asInt(map['playtimeMinutes']) ?? 0,
      cover: map['cover'] is String ? map['cover'] as String : '',
      wide: map['wide'] is String ? map['wide'] as String : '',
      icon: map['icon'] is String ? map['icon'] as String : null,
      lastPlayedAt: _asInt(map['lastPlayedAt']),
      installed: map['installed'] == true,
      installPath:
          map['installPath'] is String ? map['installPath'] as String : null,
    );
  }
}

class SteamDetails {
  SteamDetails({
    required this.description,
    required this.genres,
    this.background,
    this.logo,
    this.achievementTotal,
    this.achievements,
    this.achievementItems,
  });

  String description;
  List<String> genres;
  String? background;
  String? logo;
  int? achievementTotal;
  List<int>? achievements;
  List<GameAchievement>? achievementItems;

  Map<String, dynamic> toJson() => {
        'description': description,
        'genres': genres,
        'background': background,
        'logo': logo,
        'achievementTotal': achievementTotal,
        'achievements': achievements,
        'achievementItems': achievementItems == null
            ? null
            : [for (final item in achievementItems!) item.toJson()],
      };

  factory SteamDetails.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final genres = <String>[];
    if (map['genres'] is List) {
      for (final g in map['genres'] as List) {
        if (g is String) genres.add(g);
      }
    }
    List<int>? achievements;
    if (map['achievements'] is List && (map['achievements'] as List).length >= 2) {
      final list = map['achievements'] as List;
      achievements = [_asInt(list[0]) ?? 0, _asInt(list[1]) ?? 0];
    }
    List<GameAchievement>? achievementItems;
    if (map['achievementItems'] is List) {
      achievementItems = [
        for (final item in map['achievementItems'] as List)
          GameAchievement.fromJson(item),
      ];
    }
    return SteamDetails(
      description: map['description'] is String ? map['description'] as String : '',
      genres: genres,
      background: map['background'] is String ? map['background'] as String : null,
      logo: map['logo'] is String ? map['logo'] as String : null,
      achievementTotal: _asInt(map['achievementTotal']),
      achievements: achievements,
      achievementItems: achievementItems,
    );
  }
}

class _SteamSession {
  _SteamSession({
    this.id = '',
    this.name = '',
    this.avatar = '',
    this.accessToken = '',
    this.webCookie = '',
  });

  String id;
  String name;
  String avatar;
  String accessToken;
  String webCookie;

  SteamAccount account() => SteamAccount(id: id, name: name, avatar: avatar);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'avatar': avatar,
        'accessToken': accessToken,
        'webCookie': webCookie,
      };

  factory _SteamSession.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return _SteamSession(
      id: map['id'] is String ? map['id'] as String : '',
      name: map['name'] is String ? map['name'] as String : '',
      avatar: map['avatar'] is String ? map['avatar'] as String : '',
      accessToken: map['accessToken'] is String ? map['accessToken'] as String : '',
      webCookie: map['webCookie'] is String ? map['webCookie'] as String : '',
    );
  }
}

class _CachedDetails {
  _CachedDetails({required this.fetchedAt, required this.details});
  int fetchedAt;
  SteamDetails details;

  Map<String, dynamic> toJson() => {
        'fetchedAt': fetchedAt,
        'details': details.toJson(),
      };
}

class _SteamCache {
  _SteamCache({
    this.version = cacheVersion,
    this.accountId = '',
    List<SteamGame>? games,
    Map<String, _CachedDetails>? details,
  })  : games = games ?? [],
        details = details ?? {};

  int version;
  String accountId;
  List<SteamGame> games;
  Map<String, _CachedDetails> details;

  Map<String, dynamic> toJson() => {
        'version': version,
        'accountId': accountId,
        'games': [for (final g in games) g.toJson()],
        'details': {
          for (final entry in details.entries) entry.key: entry.value.toJson(),
        },
      };

  factory _SteamCache.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final games = <SteamGame>[];
    if (map['games'] is List) {
      for (final g in map['games'] as List) {
        games.add(SteamGame.fromJson(g));
      }
    }
    final details = <String, _CachedDetails>{};
    if (map['details'] is Map) {
      for (final entry in (map['details'] as Map).entries) {
        final value = entry.value is Map
            ? Map<String, dynamic>.from(entry.value as Map)
            : <String, dynamic>{};
        details[entry.key.toString()] = _CachedDetails(
          fetchedAt: _asInt(value['fetchedAt']) ?? 0,
          details: SteamDetails.fromJson(value['details']),
        );
      }
    }
    return _SteamCache(
      version: _asInt(map['version']) ?? 0,
      accountId: map['accountId'] is String ? map['accountId'] as String : '',
      games: games,
      details: details,
    );
  }
}

