
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../achievements.dart';
import '../couch_mode/pad_keys.dart';
import '../art_cache.dart';
import '../epic.dart';
import '../game_library.dart';
import '../smooth_scroll.dart';
import '../steam.dart' show steamAchievementRates;
import '../tokens.dart';
import '../widgets.dart';
import 'achievement_progress.dart';
import 'achievement_sets.dart';

const achievementSorts = [
  'Default',
  'Name (A–Z)',
  'Name (Z–A)',
  'Unlocked first',
  'Locked first',
  'Rarest first',
];

class AchievementsDialog extends StatefulWidget {
  const AchievementsDialog({
    super.key,
    required this.game,
    this.rates = steamAchievementRates,
  });

  final ValueNotifier<Game> game;

  /// How many players have each achievement, in percent.
  final Future<Map<String, double>> Function(int appid) rates;

  @override
  State<AchievementsDialog> createState() => AchievementsDialogState();
}

class AchievementsDialogState extends State<AchievementsDialog> {
  final SmoothScrollController _scroll = SmoothScrollController();
  final TextEditingController _search = TextEditingController();
  late String _tab = effectiveAchievementStore(widget.game.value);
  String _sort = achievementSorts.first;
  bool? _epicSignedIn;
  Map<String, double> _rates = const {};

  double? _rate(GameAchievement item) =>
      item.store == 'Epic' ? null : _rates[item.id];

  Future<void> _loadRates(int appid) async {
    try {
      final rates = await widget.rates(appid);
      if (mounted) setState(() => _rates = rates);
    } catch (_) {
      // The list is complete without them.
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.game.value.steamId case final appid?) {
      unawaited(_loadRates(appid));
    }
    if (achievementStores(widget.game.value).contains('Epic')) {
      epicAccount().then((account) {
        if (mounted) setState(() => _epicSignedIn = account != null);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  List<String> _terms() => _search.text
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((term) => term.isNotEmpty)
      .toList();

  bool _matchesSearch(GameAchievement item, List<String> terms) {
    if (terms.isEmpty) return true;
    final haystack = '${item.title} ${item.description}'.toLowerCase();
    return terms.every(haystack.contains);
  }

  List<GameAchievement> _shownItems(List<GameAchievement> items) {
    final terms = _terms();
    final shown = [
      for (final item in items)
        if (_matchesSearch(item, terms)) item,
    ];
    switch (_sort) {
      case 'Name (A–Z)':
        shown.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case 'Name (Z–A)':
        shown.sort((a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()));
      case 'Unlocked first':
        shown.sort((a, b) {
          if (a.unlocked != b.unlocked) return a.unlocked ? -1 : 1;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      case 'Rarest first':
        shown.sort(
          (a, b) => (_rate(a) ?? 101).compareTo(_rate(b) ?? 101),
        );
      case 'Locked first':
        shown.sort((a, b) {
          if (a.unlocked != b.unlocked) return a.unlocked ? 1 : -1;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
    }
    return shown;
  }

  String _emptyMessage(String tab) {
    if (tab == 'Epic') {
      if (_epicSignedIn == false) {
        return 'Log in to Epic Games in Stores to load Epic achievements.';
      }
      if (_epicSignedIn == true) {
        return 'No Epic achievements are available for this game.';
      }
      return 'No Epic achievements loaded.';
    }
    if (tab == 'Steam') {
      return 'Steam achievements are not loaded for this game.';
    }
    return 'No achievements found for this game.';
  }

  @override
  Widget build(BuildContext context) {
    return PadKeys(
        onKey: (key) => steerPage(_scroll, key),
        child: Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  Navigator.of(context).pop();
                  return null;
                },
              ),
            },
            child: Focus(
              autofocus: true,
              child: ValueListenableBuilder<Game>(
                valueListenable: widget.game,
                builder: (context, game, _) {
                  final stores = achievementStores(game);
                  final tabs = <(String, String)>[
                    for (final store in stores) (store, storeLabel(store)),
                    ('Total', 'Total'),
                  ];
                  final currentTab = tabs.any((tab) => tab.$1 == _tab)
                      ? _tab
                      : 'Total';
                  final set = currentTab == 'Total'
                      ? totalSet(game)
                      : setForStore(game, currentTab);
                  final items = set?.items ?? const <GameAchievement>[];
                  final shownItems = _shownItems(items);
                  final total = set?.totalCount;
                  final unlocked = set?.unlockedCount;
                  final multipleStores = stores.length > 1;
                  final percent = unlocked != null &&
                          total != null &&
                          total > 0
                      ? (100 * unlocked / total).round()
                      : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CssText(
                                    'Achievements',
                                    style: gs(24,
                                        weight: 700, color: C.onSurface),
                                  ),
                                  const SizedBox(height: 2),
                                  CssText.raw(
                                    game.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: gs(14,
                                        color: C.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            Pressable(
                              onTap: () => Navigator.of(context).pop(),
                              focusRadius: S.full,
                              semanticLabel: 'Close achievements',
                              builder: (context, state) {
                                return CssBox('achievements',
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: state.hovered
                                        ? C.surfaceContainerHighest
                                        : Colors.transparent,
                                    borderRadius:
                                        BorderRadius.circular(S.full),
                                  ),
                                  child: SymbolIcon(
                                    'close',
                                    size: 22,
                                    color: C.onSurfaceVariant,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final tab in tabs)
                              ChipButton(
                                label: tab.$2,
                                selected: currentTab == tab.$1,
                                onTap: () {
                                  setState(() => _tab = tab.$1);
                                  if (_scroll.hasClients) _scroll.jumpTo(0);
                                },
                              ),
                          ],
                        ),
                      ),
                      if (total != null) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (unlocked != null) ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    CssText(
                                      '$unlocked / $total',
                                      style: gs(28,
                                          weight: 600,
                                          lineHeight: 1.2,
                                          color: C.onSurface),
                                    ),
                                    const SizedBox(width: 8),
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: CssText(
                                        '${percent ?? 0}% complete',
                                        style: gs(14,
                                            color: C.onSurfaceVariant),
                                      ),
                                    ),
                                    const Spacer(),
                                    if (currentTab != 'Total' && multipleStores)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 3),
                                        child: CssText(
                                          storeLabel(currentTab),
                                          style: gs(14,
                                              color: C.onSurfaceVariant),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                AchievementProgress(
                                  value: unlocked,
                                  max: total,
                                ),
                              ] else
                                CssText(
                                  '$total achievements',
                                  style: gs(20,
                                      weight: 500, color: C.onSurface),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ] else
                        const SizedBox(height: 8),
                      if (items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: SearchField(
                                  controller: _search,
                                  hintText: tr('Search achievements'),
                                  onChanged: (_) {
                                    setState(() {});
                                    if (_scroll.hasClients) _scroll.jumpTo(0);
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              ChoiceButton(
                                options: achievementSorts,
                                value: _sort,
                                onChange: (value) {
                                  setState(() => _sort = value);
                                  if (_scroll.hasClients) _scroll.jumpTo(0);
                                },
                                width: 180,
                              ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: items.isEmpty
                            ? Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 8, 24, 24),
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: CssText(
                                    _emptyMessage(currentTab),
                                    style: gs(15,
                                        lineHeight: 22 / 15,
                                        color: C.onSurfaceVariant),
                                  ),
                                ),
                              )
                            : shownItems.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        24, 8, 24, 24),
                                    child: Align(
                                      alignment: Alignment.topLeft,
                                      child: CssText(
                                        'No achievements match your search.',
                                        style: gs(15,
                                            lineHeight: 22 / 15,
                                            color: C.onSurfaceVariant),
                                      ),
                                    ),
                                  )
                                : Scrollbar(
                                    controller: _scroll,
                                    thumbVisibility: false,
                                    radius: Radius.circular(S.xs * .75),
                                    thickness: 5,
                                    child: ListView.separated(
                                      controller: _scroll,
                                      padding: const EdgeInsets.fromLTRB(
                                          24, 0, 24, 24),
                                      itemCount: shownItems.length,
                                      separatorBuilder: (_, _) =>
                                          const SizedBox(height: 8),
                                      itemBuilder: (context, index) =>
                                          _AchievementRow(
                                        item: shownItems[index],
                                        rate: _rate(shownItems[index]),
                                        showStore: currentTab == 'Total' &&
                                            multipleStores,
                                      ),
                                    ),
                                  ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
    );
  }
}

class _AchievementRow extends StatelessWidget {
  const _AchievementRow({
    required this.item,
    required this.showStore,
    this.rate,
  });

  final GameAchievement item;
  final double? rate;
  final bool showStore;

  @override
  Widget build(BuildContext context) {
    final hasIcon = item.icon != null && item.icon!.isNotEmpty;
    return CssBox('achievement',
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Opacity(
            opacity: item.unlocked ? 1 : 0.5,
            child: CssBox('achievement-icon',
              width: 48,
              height: 48,
              alignment: Alignment.center,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: C.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(S.m),
              ),
              child: hasIcon
                  ? ArtImage(url: item.icon, fit: BoxFit.cover)
                  : SymbolIcon(
                      item.unlocked ? 'emoji_events' : 'lock',
                      size: 22,
                      color: item.unlocked
                          ? C.primary
                          : C.onSurfaceVariant,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: CssText.raw(
                        item.title,
                        style: gs(15,
                            weight: 600,
                            lineHeight: 20 / 15,
                            color: item.unlocked
                                ? C.onSurface
                                : C.onSurfaceVariant),
                      ),
                    ),
                    if (showStore && item.store.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: CssBox('achievement-badge',
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: C.secondaryContainer,
                            borderRadius: BorderRadius.circular(S.full),
                          ),
                          child: CssText(
                            storeLabel(item.store),
                            style: gs(11,
                                weight: 500,
                                color: C.onSecondaryContainer),
                          ),
                        ),
                      ),
                    if (item.unlocked)
                      Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: SymbolIcon(
                          'check',
                          size: 18,
                          color: C.primary,
                        ),
                      ),
                  ],
                ),
                if (item.description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: LinkText.raw(
                      item.description,
                      style: gs(13.33,
                          lineHeight: 1.35, color: C.onSurfaceVariant),
                    ),
                  ),
                if (item.unlocked && item.unlockedAt != null || rate != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 12,
                      children: [
                        if (item.unlocked && item.unlockedAt != null)
                          CssText(
                            'Unlocked ${item.unlockedAt}',
                            style: gs(12, color: C.primary),
                          ),
                        if (rate case final rate?)
                          CssText(
                            '${rate.toStringAsFixed(1)}% of players'
                            '${rate < 10 ? ' · Rare' : ''}',
                            style: gs(
                              12,
                              weight: rate < 10 ? 600 : 400,
                              color:
                                  rate < 10 ? C.tertiary : C.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

