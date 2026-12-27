class GameAchievement {
  const GameAchievement({
    this.id = '',
    required this.title,
    this.description = '',
    this.icon,
    this.unlocked = false,
    this.unlockedAt,
    this.hidden = false,
    this.store = '',
  });

  final String id;
  final String title;
  final String description;
  final String? icon;
  final bool unlocked;
  final String? unlockedAt;
  final bool hidden;
  final String store;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'icon': icon,
        'unlocked': unlocked,
        'unlockedAt': unlockedAt,
        'hidden': hidden,
        'store': store,
      };

  factory GameAchievement.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    String? text(String key) =>
        map[key] is String && (map[key] as String).trim().isNotEmpty
            ? (map[key] as String).trim()
            : null;
    return GameAchievement(
      id: text('id') ?? '',
      title: text('title') ?? 'Achievement',
      description: text('description') ?? '',
      icon: text('icon'),
      unlocked: map['unlocked'] == true,
      unlockedAt: text('unlockedAt'),
      hidden: map['hidden'] == true,
      store: text('store') ?? '',
    );
  }
}

class AchievementSet {
  const AchievementSet({this.items = const [], this.unlocked, this.total});

  final List<GameAchievement> items;
  final int? unlocked;
  final int? total;

  int? get totalCount =>
      total ?? (items.isNotEmpty ? items.length : null);

  int? get unlockedCount => unlocked ??
      (items.isNotEmpty
          ? items.where((achievement) => achievement.unlocked).length
          : null);

  bool get hasAny => totalCount != null || items.isNotEmpty;

  AchievementSet withStore(String store) => AchievementSet(
        items: [
          for (final item in items)
            item.store.isNotEmpty
                ? item
                : GameAchievement(
                    id: item.id,
                    title: item.title,
                    description: item.description,
                    icon: item.icon,
                    unlocked: item.unlocked,
                    unlockedAt: item.unlockedAt,
                    hidden: item.hidden,
                    store: store,
                  ),
        ],
        unlocked: unlocked,
        total: total,
      );

  Map<String, dynamic> toJson() => {
        'items': [for (final item in items) item.toJson()],
        'unlocked': unlocked,
        'total': total,
      };

  factory AchievementSet.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final items = <GameAchievement>[];
    if (map['items'] is List) {
      for (final item in map['items'] as List) {
        items.add(GameAchievement.fromJson(item));
      }
    }
    return AchievementSet(
      items: items,
      unlocked: _int(map['unlocked']),
      total: _int(map['total']),
    );
  }
}

int? _int(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}
