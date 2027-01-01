import 'dart:async';

import 'game_library.dart';
import 'shelves.dart';

const librarySorts = [
  'Name (A–Z)',
  'Name (Z–A)',
  'Recently played',
  'Playtime',
  'Size on disk',
  releaseSort,
  reviewSort,
  metacriticSort,
  friendsSort,
  addedSort,
  achievedSort,
];

const releaseSort = 'Release date';
const reviewSort = 'Steam reviews';
const metacriticSort = 'Metacritic score';
const friendsSort = 'Friends playing';
const addedSort = 'Date added';
const achievedSort = 'Achievements';

const factSorts = {releaseSort, reviewSort, metacriticSort};

void learnSort(String sort, List<Game> games) {
  if (sort == addedSort) unawaited(shelves.learnAdded());
  if (sort == achievedSort) unawaited(shelves.learnAchieved(games));
}

List<Game> sortGames(
  List<Game> games,
  String sort, {
  int Function(Game game)? friendsIn,
}) {
  final num Function(Game game)? value = switch (sort) {
    'Playtime' => _playtimeMinutes,
    'Size on disk' => _sizeBytes,
    'Recently played' => (game) => game.lastPlayedAt,
    releaseSort => (game) => shelves.facts[game.steamId]?.releasedAt ?? 0,
    reviewSort => (game) => shelves.facts[game.steamId]?.review ?? 0,
    metacriticSort => (game) => shelves.facts[game.steamId]?.metacritic ?? 0,
    friendsSort => (game) => friendsIn?.call(game) ?? 0,
    addedSort => (game) => addedAt(game) ?? 0,
    // Those without achievements come last.
    achievedSort => (game) => switch (achieved(game)) {
        (final done, final all) => done / all,
        null => -1,
      },
    _ => null,
  };
  if (value == null) {
    // They already are in the order of their names.
    return sort == 'Name (Z–A)' ? games.reversed.toList() : games;
  }
  final values = {for (final game in games) game: value(game)};
  final places = {for (final (place, game) in games.indexed) game: place};
  return [...games]..sort((a, b) {
      final result = values[b]!.compareTo(values[a]!);
      return result != 0 ? result : places[a]!.compareTo(places[b]!);
    });
}

/// Only the user's own were added by them.
int? addedAt(Game game) => game.store == 'Steam' && game.steamOwner == null
    ? shelves.added[game.steamId]
    : null;

(int, int)? achieved(Game game) =>
    game.store == 'Steam' && game.steamOwner == null
        ? shelves.achieved[game.steamId]
        : null;

int _playtimeMinutes(Game game) {
  final text = game.playtime ?? '';
  final hours = RegExp(r'(\d+)\s*h').firstMatch(text);
  final minutes = RegExp(r'(\d+)\s*m').firstMatch(text);
  return (int.tryParse(hours?.group(1) ?? '') ?? 0) * 60 +
      (int.tryParse(minutes?.group(1) ?? '') ?? 0);
}

double _sizeBytes(Game game) {
  final match = RegExp(r'([\d.]+)\s*(KB|MB|GB|TB)', caseSensitive: false)
      .firstMatch(game.size ?? '');
  if (match == null) return 0;
  final value = double.tryParse(match.group(1)!) ?? 0;
  const factors = {
    'KB': 1024.0,
    'MB': 1024.0 * 1024,
    'GB': 1024.0 * 1024 * 1024,
    'TB': 1024.0 * 1024 * 1024 * 1024,
  };
  return value * (factors[match.group(2)!.toUpperCase()] ?? 1);
}
