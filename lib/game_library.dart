import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'achievements.dart';
import 'epic.dart';
import 'files.dart';
import 'game_mode.dart';
import 'game_process.dart';
import 'paths.dart';
import 'platform.dart';
import 'plugins/games.dart';
import 'playtime/tracker.dart';
import 'steam.dart';

part 'game_library/entries.dart';
part 'game_library/formatting.dart';
part 'game_library/steam_games.dart';
part 'game_library/own_art.dart';
part 'game_library/saved.dart';
part 'game_library/local.dart';
part 'game_library/combine.dart';
part 'game_library/library.dart';
part 'game_library/actions.dart';
part 'game_library/uninstall.dart';


const artSlots = [
  ('cover', 'Cover', '600 × 900 px'),
  ('background', 'Background', '3840 × 1240 px'),
  ('logo', 'Logo', '1280 px wide or 720 px tall'),
  ('wide', 'Wide cover', '920 × 430 px'),
  ('icon', 'App icon', '256 × 256 px'),
];

class GameArt {
  GameArt({this.cover, this.background, this.logo, this.wide, this.icon});

  String? cover;
  String? background;
  String? logo;
  String? wide;
  String? icon;

  String? operator [](String key) {
    switch (key) {
      case 'cover':
        return cover;
      case 'background':
        return background;
      case 'logo':
        return logo;
      case 'wide':
        return wide;
      case 'icon':
        return icon;
    }
    return null;
  }

  void set(String key, String? value) {
    switch (key) {
      case 'cover':
        cover = value;
      case 'background':
        background = value;
      case 'logo':
        logo = value;
      case 'wide':
        wide = value;
      case 'icon':
        icon = value;
    }
  }

  GameArt copy() => GameArt(
        cover: cover,
        background: background,
        logo: logo,
        wide: wide,
        icon: icon,
      );

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (cover != null) map['cover'] = cover;
    if (background != null) map['background'] = background;
    if (logo != null) map['logo'] = logo;
    if (wide != null) map['wide'] = wide;
    if (icon != null) map['icon'] = icon;
    return map;
  }

  factory GameArt.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    String? pick(String key) => map[key] is String ? map[key] as String : null;
    return GameArt(
      cover: pick('cover'),
      background: pick('background'),
      logo: pick('logo'),
      wide: pick('wide'),
      icon: pick('icon'),
    );
  }
}

class Game {
  Game({
    required this.id,
    required this.name,
    required this.store,
    required this.installed,
    required this.favorite,
    required this.art,
    required this.description,
    required this.genres,
    this.epic,
    this.steamAppId,
    this.steamOwner,
    this.shortcut,
    this.outdated = false,
    this.family = false,
    this.installPath,
    this.lastPlayed,
    this.lastPlayedAt = 0,
    this.playtime,
    this.size,
    this.achievements,
    this.achievementTotal,
    Map<String, AchievementSet>? achievementSets,
    this.achievementPriority = '',
  }) : achievementSets = achievementSets ?? {};

  final int id;
  String name;
  final String store;
  final EpicEntry? epic;
  final int? steamAppId;

  /// Set when Steam has to switch to another account for this game.
  final SteamAccount? steamOwner;

  /// Set when the game was added to Steam by hand.
  final SteamShortcut? shortcut;

  /// Whether its store has an update for it.
  final bool outdated;

  /// Lent by someone in the user's Steam family.
  final bool family;
  bool get elsewhere => steamOwner != null && !installed && epic == null;
  final String? installPath;
  int? get steamId =>
      steamAppId ?? (store == 'Steam' && id < 0 ? -id : null);
  List<String> get stores => [store, if (store != 'Epic' && epic != null) 'Epic'];
  final bool installed;
  bool favorite;
  GameArt art;
  String description;
  List<String> genres;
  final String? lastPlayed;

  /// The same in seconds since 1970, or 0.
  final int lastPlayedAt;
  final String? playtime;
  final String? size;
  List<int>? achievements;
  int? achievementTotal;
  Map<String, AchievementSet> achievementSets;
  String achievementPriority;

  Game copyWith({
    EpicEntry? epic,
    int? steamAppId,
    String? installPath,
    bool? installed,
    bool? outdated,
    String? name,
    bool? favorite,
    GameArt? art,
    String? description,
    List<String>? genres,
    List<int>? achievements,
    int? achievementTotal,
    Map<String, AchievementSet>? achievementSets,
    String? achievementPriority,
    String? playtime,
    String? lastPlayed,
    int? lastPlayedAt,
  }) {
    return Game(
      id: id,
      name: name ?? this.name,
      store: store,
      epic: epic ?? this.epic,
      steamAppId: steamAppId ?? this.steamAppId,
      steamOwner: steamOwner,
      shortcut: shortcut,
      outdated: outdated ?? this.outdated,
      family: family,
      installPath: installPath ?? this.installPath,
      installed:
          installed ?? (this.installed || epic?.installPath != null),
      favorite: favorite ?? this.favorite,
      art: art ?? this.art,
      description: description ?? this.description,
      genres: genres ?? this.genres,
      lastPlayed: lastPlayed ?? this.lastPlayed,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
      playtime: playtime ?? this.playtime,
      size: size,
      achievements: achievements ?? this.achievements,
      achievementTotal: achievementTotal ?? this.achievementTotal,
      achievementSets: achievementSets ?? this.achievementSets,
      achievementPriority: achievementPriority ?? this.achievementPriority,
    );
  }
}

/// The games played last, the newest first.
List<Game> recentGames(List<Game> games, [int count = 5]) {
  final played = [
    for (final game in games)
      if (game.lastPlayedAt > 0) game,
  ]..sort((a, b) => b.lastPlayedAt.compareTo(a.lastPlayedAt));
  return played.take(count).toList();
}
