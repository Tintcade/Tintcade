part of '../game_library.dart';

String _priority(dynamic value) {
  if (value is String &&
      (value == 'Steam' || value == 'Epic' || value == 'Total')) {
    return value;
  }
  return '';
}

class LocalEntry {
  LocalEntry({
    required this.id,
    required this.name,
    required this.executable,
    required this.favorite,
    required this.art,
    this.achievementPriority = '',
  });

  final int id;
  String name;
  final String executable;
  bool favorite;
  GameArt art;
  String achievementPriority;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'executable': executable,
        'favorite': favorite,
        'art': art.toJson(),
        if (achievementPriority.isNotEmpty)
          'achievementPriority': achievementPriority,
      };

  factory LocalEntry.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return LocalEntry(
      id: map['id'] is num ? (map['id'] as num).toInt() : 0,
      name: map['name'] is String ? map['name'] as String : '',
      executable: map['executable'] is String ? map['executable'] as String : '',
      favorite: map['favorite'] == true,
      art: GameArt.fromJson(map['art']),
      achievementPriority: _priority(map['achievementPriority']),
    );
  }
}

class SavedGame {
  SavedGame({
    required this.id,
    required this.name,
    required this.art,
    required this.favorite,
    this.achievementPriority = '',
  });

  final int id;
  String name;
  GameArt art;
  bool favorite;
  String achievementPriority;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'art': art.toJson(),
        'favorite': favorite,
        if (achievementPriority.isNotEmpty)
          'achievementPriority': achievementPriority,
      };

  factory SavedGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return SavedGame(
      id: map['id'] is num ? (map['id'] as num).toInt() : 0,
      name: map['name'] is String ? map['name'] as String : '',
      art: GameArt.fromJson(map['art']),
      favorite: map['favorite'] == true,
      achievementPriority: _priority(map['achievementPriority']),
    );
  }
}

class LibraryLoad {
  const LibraryLoad({
    required this.games,
    required this.steamError,
    required this.steamCount,
  });

  final List<Game> games;
  final String steamError;
  final int steamCount;
}

GameArt mergeArt(GameArt primary, GameArt fallback) => GameArt(
      cover: primary.cover ?? fallback.cover,
      background: primary.background ?? fallback.background,
      logo: primary.logo ?? fallback.logo,
      wide: primary.wide ?? fallback.wide,
      icon: primary.icon ?? fallback.icon,
    );

class SteamDetailsUpdate {
  const SteamDetailsUpdate({
    required this.description,
    required this.genres,
    required this.art,
    this.achievementTotal,
    this.achievements,
    this.achievementItems,
  });

  final String description;
  final List<String> genres;
  final GameArt art;
  final int? achievementTotal;
  final List<int>? achievements;
  final List<GameAchievement>? achievementItems;
}

Game localGame(LocalEntry entry) => Game(
      id: entry.id,
      name: entry.name,
      store: 'Local',
      installed: true,
      favorite: entry.favorite,
      art: entry.art,
      description: '',
      genres: [],
      achievementPriority: entry.achievementPriority,
    );

