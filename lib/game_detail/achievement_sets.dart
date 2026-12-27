import '../../achievements.dart';
import '../../game_library.dart';

typedef SaveGame = Future<void> Function(Game next);

String storeLabel(String store) => store == 'Epic' ? 'Epic Games' : store;

List<String> achievementStores(Game game) {
  final stores = <String>[];
  void add(String store) {
    if (store != 'Local' && !stores.contains(store)) stores.add(store);
  }
  for (final store in game.stores) {
    add(store);
  }
  for (final store in game.achievementSets.keys) {
    add(store);
  }
  return stores;
}

AchievementSet? setForStore(Game game, String store) {
  final set = game.achievementSets[store];
  if (set != null && set.hasAny) return set;
  if (store == game.store && game.achievements != null) {
    final list = game.achievements!;
    final total = game.achievementTotal ??
        (list.length >= 2 ? list[1] : null);
    final unlocked = list.isNotEmpty ? list[0] : null;
    if (total != null || unlocked != null) {
      return AchievementSet(unlocked: unlocked, total: total);
    }
  }
  if (store == game.store && game.achievementTotal != null) {
    return AchievementSet(total: game.achievementTotal);
  }
  return set;
}

AchievementSet totalSet(Game game) {
  final sets = <AchievementSet>[];
  for (final store in achievementStores(game)) {
    final set = setForStore(game, store);
    if (set != null && set.hasAny) sets.add(set);
  }
  if (sets.isEmpty) return const AchievementSet();
  final items = <GameAchievement>[];
  var total = 0;
  var unlocked = 0;
  var unlockedKnown = true;
  for (final set in sets) {
    items.addAll(set.items);
    total += set.totalCount ?? 0;
    final count = set.unlockedCount;
    if (count == null) {
      unlockedKnown = false;
    } else {
      unlocked += count;
    }
  }
  return AchievementSet(
    items: items,
    unlocked: unlockedKnown && total > 0 ? unlocked : null,
    total: total > 0 ? total : (items.isNotEmpty ? items.length : null),
  );
}

String effectiveAchievementStore(Game game) {
  final stores = achievementStores(game);
  final priority = game.achievementPriority;
  if (priority == 'Total') return 'Total';
  if (priority.isNotEmpty && stores.contains(priority)) return priority;
  if (stores.contains(game.store)) return game.store;
  return stores.isEmpty ? 'Total' : stores.first;
}

AchievementSet? priorityAchievementSet(Game game) {
  final key = effectiveAchievementStore(game);
  if (key == 'Total') return totalSet(game);
  return setForStore(game, key);
}

bool hasAchievements(Game game) {
  if (game.achievementSets.values.any((set) => set.hasAny)) return true;
  return game.achievements != null || game.achievementTotal != null;
}
