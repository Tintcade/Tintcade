import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'achievements.dart';
import 'art_cache.dart';
import 'epic.dart';
import 'game_library.dart';
import 'game_action.dart';
import 'platform.dart' show errorText;
import 'smooth_scroll.dart';
import 'tokens.dart';
import 'widgets.dart';

typedef SaveGame = Future<void> Function(Game next);

String storeLabel(String store) => store == 'Epic' ? 'Epic Games' : store;

List<String> _achievementStores(Game game) {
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

AchievementSet? _setForStore(Game game, String store) {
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

AchievementSet _totalSet(Game game) {
  final sets = <AchievementSet>[];
  for (final store in _achievementStores(game)) {
    final set = _setForStore(game, store);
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

String _effectiveAchievementStore(Game game) {
  final stores = _achievementStores(game);
  final priority = game.achievementPriority;
  if (priority == 'Total') return 'Total';
  if (priority.isNotEmpty && stores.contains(priority)) return priority;
  if (stores.contains(game.store)) return game.store;
  return stores.isEmpty ? 'Total' : stores.first;
}

AchievementSet? _priorityAchievementSet(Game game) {
  final key = _effectiveAchievementStore(game);
  if (key == 'Total') return _totalSet(game);
  return _setForStore(game, key);
}

bool _hasAchievements(Game game) {
  if (game.achievementSets.values.any((set) => set.hasAny)) return true;
  return game.achievements != null || game.achievementTotal != null;
}

class ContainedArt extends StatefulWidget {
  const ContainedArt({
    super.key,
    required this.url,
    required this.maxWidth,
    required this.maxHeight,
    this.onFailed,
  });

  final String? url;
  final double maxWidth;
  final double maxHeight;
  final VoidCallback? onFailed;

  @override
  State<ContainedArt> createState() => _ContainedArtState();
}

class _ContainedArtState extends State<ContainedArt> {
  ArtData? _data;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ContainedArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    final url = widget.url;
    final request = ++_request;
    _failed = false;
    _data = null;
    if (url == null || url.isEmpty) return;
    final cached = ArtCache.peek(url);
    if (cached != null) {
      _data = cached;
      return;
    }
    ArtCache.load(url).then((data) {
      if (!mounted || request != _request) return;
      if (data == null) {
        setState(() => _failed = true);
        widget.onFailed?.call();
      } else {
        setState(() => _data = data);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _failed ? null : _data;
    if (data == null) return const SizedBox.shrink();
    final natural = Size(
      (data.width ?? 1).toDouble(),
      (data.height ?? 1).toDouble(),
    );
    final fitted = applyBoxFit(
      BoxFit.contain,
      natural,
      Size(widget.maxWidth, widget.maxHeight),
    ).destination;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.memory(
      data.bytes,
      width: fitted.width,
      height: fitted.height,
      fit: BoxFit.contain,
      cacheWidth: (fitted.width * dpr).round(),
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _failed = true);
          widget.onFailed?.call();
        });
        return const SizedBox.shrink();
      },
    );
  }
}

class GameDetail extends StatefulWidget {
  const GameDetail({
    super.key,
    required this.game,
    required this.origin,
    required this.onBack,
    required this.save,
    required this.useGameBackground,
  });

  final Game game;
  final String origin;
  final VoidCallback onBack;
  final SaveGame save;
  final bool useGameBackground;

  @override
  State<GameDetail> createState() => _GameDetailState();
}

class _GameDetailState extends State<GameDetail> {
  bool _editing = false;
  bool _achievementsOpening = false;
  bool _busy = false;
  String _status = '';
  bool _logoFailed = false;
  bool _menuOpen = false;
  bool _menuHovered = false;
  final bool _menuPressed = false;
  final OverlayPortalController _menuPortal = OverlayPortalController();
  final LayerLink _menuLink = LayerLink();
  final Object _menuTapGroup = Object();
  final GlobalKey _achievementsKey = GlobalKey();
  late final ValueNotifier<Game> _gameNotifier;

  @override
  void initState() {
    super.initState();
    _gameNotifier = ValueNotifier<Game>(widget.game);
  }

  @override
  void dispose() {
    _gameNotifier.dispose();
    super.dispose();
  }

  void _setMenu(bool open) {
    if (open == _menuOpen) return;
    setState(() => _menuOpen = open);
    if (open) {
      _menuPortal.show();
    } else {
      _menuPortal.hide();
    }
  }

  @override
  void didUpdateWidget(covariant GameDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game != widget.game) {
      _gameNotifier.value = widget.game;
    }
    if (oldWidget.game.id != widget.game.id) {
      _logoFailed = false;
      _status = '';
    }
    if (oldWidget.game.art.logo != widget.game.art.logo) {
      _logoFailed = false;
    }
  }



  Future<void> _toggleFavorite() async {
    setState(() => _busy = true);
    try {
      await widget.save(
        widget.game.copyWith(favorite: !widget.game.favorite),
      );
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not save favorite.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFolder() async {
    try {
      final result = await showGameFolder(widget.game);
      if (mounted) setState(() => _status = result);
    } catch (e) {
      if (mounted) setState(() => _status = errorText(e));
    }
  }

  Future<void> _openArtEditor() async {
    if (_editing) return;
    _setMenu(false);
    setState(() => _editing = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _ArtEditorDialog(
        game: widget.game,
        save: widget.save,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _setAchievementPriority(String priority) async {
    try {
      await widget.save(widget.game.copyWith(achievementPriority: priority));
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not save settings.');
    }
  }

  Future<void> _openSettings() async {
    if (_editing) return;
    _setMenu(false);
    setState(() => _editing = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _GameSettingsDialog(
        game: _gameNotifier,
        onPriority: _setAchievementPriority,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _openAchievements() async {
    if (_achievementsOpening) return;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final box =
        _achievementsKey.currentContext?.findRenderObject() as RenderBox?;
    Rect? startRect;
    if (box != null && box.hasSize) {
      startRect = box.localToGlobal(Offset.zero) & box.size;
    }
    setState(() => _achievementsOpening = true);
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close achievements',
      barrierColor: fade(C.scrim, 0.65),
      transitionDuration:
          reduced ? Duration.zero : M.achievementsExpandDuration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          _AchievementsDialog(game: _gameNotifier),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        double revealAt(double value, double start, double end) {
          final x = ((value - start) / (end - start)).clamp(0.0, 1.0);
          return M.achievementsText.transform(x);
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final width =
                (constraints.maxWidth - 48).clamp(0.0, 760.0).toDouble();
            final height =
                (constraints.maxHeight - 48).clamp(0.0, 640.0).toDouble();
            final endRect = Rect.fromCenter(
              center: Offset(
                  constraints.maxWidth / 2, constraints.maxHeight / 2),
              width: width,
              height: height,
            );
            final from = startRect ??
                Rect.fromCenter(
                  center: endRect.center,
                  width: 200,
                  height: 120,
                );
            return AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final raw = animation.value;
                final closing = animation.status == AnimationStatus.reverse;
                final curve =
                    closing ? M.achievementsShrink : M.achievementsExpand;
                final t = reduced ? 1.0 : curve.transform(raw);
                final rect = reduced ? endRect : Rect.lerp(from, endRect, t)!;
                final reveal = reduced
                    ? 1.0
                    : closing
                        ? revealAt(raw, 0.55, 0.88)
                        : revealAt(raw, 0.30, 0.68);
                final color =
                    Color.lerp(C.surfaceContainerHigh, C.surfaceContainer,
                        curve.transform(reduced ? 1.0 : raw)) ??
                        C.surfaceContainer;
                return SizedBox.expand(
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: rect,
                        child: Container(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(S.xl),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: OverflowBox(
                            alignment: Alignment.center,
                            minWidth: width,
                            maxWidth: width,
                            minHeight: height,
                            maxHeight: height,
                            child: Transform.scale(
                              scale: reduced ? 1.0 : 0.97 + 0.03 * reveal,
                              child: Opacity(
                                opacity: reveal,
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
    if (!mounted) return;
    if (!reduced) {
      await Future<void>.delayed(M.achievementsExpandDuration);
      if (!mounted) return;
    }
    setState(() => _achievementsOpening = false);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final hasBackdrop = !widget.useGameBackground &&
        game.art.background != null &&
        game.art.background!.isNotEmpty;

    final stats = <(String, String?)>[
      ('Playtime', game.playtime),
      ('Last played', game.lastPlayed),
      ('Size on disk', game.size),
    ].where((entry) => entry.$2 != null && entry.$2!.isNotEmpty).toList();

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          if (_menuOpen) {
            _setMenu(false);
          } else {
            widget.onBack();
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth <= 680;
          final aside = SizedBox(
            width: narrow ? 200 : 300,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 300 / 420,
                  child: Cover(
                    game: game,
                    radius: S.xl,
                    labelSize: L.coverType,
                  ),
                ),
                const SizedBox(height: 12),
                CssButton(
                  label: 'Back to ${widget.origin}',
                  kind: CssButtonKind.text,
                  icon: 'arrow_back',
                  iconSize: 22,
                  onTap: widget.onBack,
                ),
              ],
            ),
          );

          final infoChildren = <Widget>[];
          void addGap() {
            if (infoChildren.isNotEmpty) infoChildren.add(const SizedBox(height: 12));
          }

          addGap();
          infoChildren.add(_buildHeading(game, hasBackdrop));
          addGap();
          infoChildren.add(_buildActions(game));
          if (stats.isNotEmpty) {
            addGap();
            infoChildren.add(
              Row(
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: _statCard(stats[i].$1, stats[i].$2!)),
                  ],
                ],
              ),
            );
          }
          final about = game.description.isNotEmpty;
          final achieve = _hasAchievements(game);
          if (about || achieve) {
            addGap();
            if (about && achieve) {
              infoChildren.add(
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: _aboutCard(game)),
                    const SizedBox(width: 12),
                    Expanded(flex: 1, child: _achievementsCard(game)),
                  ],
                ),
              );
            } else if (about) {
              infoChildren.add(_aboutCard(game));
            } else {
              infoChildren.add(_achievementsCard(game));
            }
          }

          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: infoChildren,
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                aside,
                const SizedBox(height: 32),
                info,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              aside,
              const SizedBox(width: 32),
              Expanded(child: info),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHeading(Game game, bool hasBackdrop) {
    final showLogo = game.art.logo != null &&
        game.art.logo!.isNotEmpty &&
        !_logoFailed;
    final headingTitle = showLogo
        ? ContainedArt(
            url: game.art.logo,
            maxWidth: 220,
            maxHeight: 72,
            onFailed: () {
              if (mounted) setState(() => _logoFailed = true);
            },
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (game.art.icon != null && game.art.icon!.isNotEmpty) ...[
                SizedBox(
                  width: 36,
                  height: 36,
                  child: ArtImage(url: game.art.icon, fit: BoxFit.contain),
                ),
                const SizedBox(width: 12),
              ],
              Flexible(
                child: Text(
                  game.name,
                  style: gs(40,
                      weight: 450,
                      lineHeight: 1.15,
                      letterSpacingEm: -0.035,
                      color: C.onSurface),
                ),
              ),
            ],
          );

    final content = Padding(
      padding: hasBackdrop
          ? const EdgeInsets.all(16)
          : const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          showLogo
              ? headingTitle
              : Row(children: [Flexible(child: headingTitle)]),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '${game.stores.map(storeLabel).join(' · ')} · ${game.installed ? 'Installed' : 'Not installed'}',
              style: gs(16, color: C.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(S.l),
      child: Stack(
        children: [
          if (hasBackdrop)
            Positioned.fill(
              child: Opacity(
                opacity: 0.24,
                child: ArtImage(
                  url: game.art.background,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          content,
        ],
      ),
    );
  }

  Widget _buildActions(Game game) {
    final favoriteBg = game.favorite
        ? C.primary
        : _busy
            ? C.surfaceContainerHighest
            : C.secondaryContainer;
    final favoriteFg = game.favorite
        ? C.onPrimary
        : _busy
            ? C.onSurfaceVariant
            : C.onSecondaryContainer;

    Widget moreMenu() {
      return CompositedTransformTarget(
        link: _menuLink,
        child: TapRegion(
          groupId: _menuTapGroup,
          child: OverlayPortal(
            controller: _menuPortal,
            overlayChildBuilder: (context) {
              return Align(
                alignment: Alignment.topLeft,
                child: CompositedTransformFollower(
                  link: _menuLink,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomLeft,
                  offset: const Offset(0, 6),
                  child: TapRegion(
                    groupId: _menuTapGroup,
                    onTapOutside: (_) => _setMenu(false),
                    child: IntrinsicWidth(
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: C.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(S.l),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CssButton(
                              label: 'Settings',
                              icon: 'settings',
                              kind: CssButtonKind.text,
                              borderRadius: S.m,
                              height: 40,
                              horizontalPadding: 14,
                              onTap: _openSettings,
                            ),
                            const SizedBox(height: 2),
                            CssButton(
                              label: 'Manage Art',
                              icon: 'image',
                              kind: CssButtonKind.text,
                              borderRadius: S.m,
                              height: 40,
                              horizontalPadding: 14,
                              onTap: _openArtEditor,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
            child: Pressable(
              onTap: () => _setMenu(!_menuOpen),
              focusRadius: S.full,
              semanticLabel: 'More options',
              builder: (context, state) {
                final hovered = _menuHovered || state.hovered;
                final pressed = _menuPressed || state.pressed;
                final bg = pressed
                    ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                    : hovered
                        ? mix(C.onSecondaryContainer, 0.08,
                            C.secondaryContainer)
                        : C.secondaryContainer;
                return MouseRegion(
                  onEnter: (_) => setState(() => _menuHovered = true),
                  onExit: (_) => setState(() => _menuHovered = false),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: M.emphasized,
                    width: 42,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(S.full),
                    ),
                    child: const SymbolIcon('more_horiz',
                        size: 22, color: C.onSecondaryContainer),
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        GameAction(game: game, onStatus: (message) {
          if (mounted && widget.game.id == game.id) {
            setState(() => _status = message);
          }
        }),
        Pressable(
          onTap: _busy ? null : _toggleFavorite,
          enabled: !_busy,
          focusRadius: S.full,
          semanticLabel: 'Favorite',
          builder: (context, state) {
            final bg = game.favorite
                ? favoriteBg
                : state.pressed
                    ? (game.favorite
                        ? favoriteBg
                        : mix(C.onSecondaryContainer, 0.12,
                            C.secondaryContainer))
                    : state.hovered && !_busy
                        ? mix(C.onSecondaryContainer, 0.08,
                            C.secondaryContainer)
                        : C.secondaryContainer;
            final inner = AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: M.emphasized,
              width: 42,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: game.favorite ? C.primary : bg,
                borderRadius: BorderRadius.circular(S.full),
              ),
              child: SymbolIcon(
                'favorite',
                size: 22,
                color: game.favorite ? favoriteFg : C.onSecondaryContainer,
              ),
            );
            return inner;
          },
        ),
        if (game.installed)
          Pressable(
            onTap: _openFolder,
            focusRadius: S.full,
            semanticLabel: 'Open folder',
            builder: (context, state) {
              final bg = state.pressed
                  ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                  : state.hovered
                      ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                      : C.secondaryContainer;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: M.emphasized,
                width: 42,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: const SymbolIcon('folder_open',
                    size: 22, color: C.onSecondaryContainer),
              );
            },
          ),
        moreMenu(),
        if (_status.isNotEmpty)
          Text(_status, style: gs(13.33)),
      ],
    );
  }

  Widget _statCard(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: gs(13.33, color: C.onSurfaceVariant)),
          Text(value, style: gs(16, weight: 700, color: C.onSurface)),
        ],
      ),
    );
  }

  Widget _aboutCard(Game game) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'About',
            style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              game.description,
              style: gs(16, color: C.onSurfaceVariant),
            ),
          ),
          if (game.genres.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final genre in game.genres)
                    Container(
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: C.secondaryContainer,
                        borderRadius: BorderRadius.circular(S.full),
                      ),
                      child: Align(
                        widthFactor: 1,
                        child: Text(
                          genre,
                          style: gs(11,
                              weight: 500,
                              lineHeight: 16 / 11,
                              color: C.onSecondaryContainer),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _achievementsCard(Game game) {
    final summary = _priorityAchievementSet(game);
    if (summary == null) return const SizedBox.shrink();
    final unlocked = summary.unlockedCount;
    final total = summary.totalCount;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = Duration(milliseconds: reduced ? 0 : 140);
    final curve = M.achievementsCard;

    return Pressable(
      key: _achievementsKey,
      onTap: _achievementsOpening ? null : _openAchievements,
      focusRadius: S.xl,
      semanticLabel: 'Open achievements',
      builder: (context, state) {
        return AnimatedContainer(
          duration: Duration(milliseconds: reduced ? 0 : 160),
          curve: curve,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: state.hovered
                ? mix(C.onSurface, 0.06, C.surfaceContainerHigh)
                : C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: AnimatedOpacity(
            opacity: _achievementsOpening ? 0 : 1,
            duration: duration,
            curve: curve,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Achievements',
                  style: gs(22,
                      weight: 500, lineHeight: 1.3, color: C.onSurface),
                ),
                if (unlocked != null && total != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 10),
                    child: Text(
                      '$unlocked / $total',
                      style: gs(28,
                          weight: 600, lineHeight: 1.2, color: C.onSurface),
                    ),
                  ),
                  _AchievementProgress(value: unlocked, max: total),
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      '${(100 * unlocked / (total == 0 ? 1 : total)).round()}% complete',
                      style: gs(16, color: C.onSurfaceVariant),
                    ),
                  ),
                ] else if (total != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '$total achievements',
                      style: gs(16, color: C.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AchievementProgress extends StatelessWidget {
  const _AchievementProgress({required this.value, required this.max});

  final int value;
  final int max;

  @override
  Widget build(BuildContext context) {
    final fraction = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Semantics(
      label: 'Achievements unlocked',
      value: '$value of $max',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          height: 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: fade(C.onSurface, 0.18)),
              ),
              FractionallySizedBox(
                widthFactor: fraction,
                child: const ColoredBox(color: C.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GameSettingsDialog extends StatelessWidget {
  const _GameSettingsDialog({required this.game, required this.onPriority});

  final ValueNotifier<Game> game;
  final Future<void> Function(String priority) onPriority;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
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
                valueListenable: game,
                builder: (context, value, _) {
                  final stores = _achievementStores(value);
                  final current = _effectiveAchievementStore(value);
                  final options = [
                    for (final store in stores) storeLabel(store),
                    'Total',
                  ];
                  final selected =
                      current == 'Total' ? 'Total' : storeLabel(current);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                        child: Text(
                          'Settings',
                          style: gs(24, weight: 700, color: C.onSurface),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                        child: Text(
                          'Choose which launcher’s achievements to prioritize on this game’s card.',
                          style: gs(14,
                              lineHeight: 20 / 14, color: C.onSurfaceVariant),
                        ),
                      ),
                      if (stores.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                          child: Text(
                            'This game has no launcher achievements.',
                            style: gs(16, color: C.onSurfaceVariant),
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Choice(
                            label: 'Achievements priority',
                            options: options,
                            value: selected,
                            onChange: (label) {
                              final key = label == 'Total'
                                  ? 'Total'
                                  : label == 'Epic Games'
                                      ? 'Epic'
                                      : label;
                              onPriority(key);
                            },
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            CssButton(
                              label: 'Close',
                              kind: CssButtonKind.text,
                              onTap: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AchievementsDialog extends StatefulWidget {
  const _AchievementsDialog({required this.game});

  final ValueNotifier<Game> game;

  @override
  State<_AchievementsDialog> createState() => _AchievementsDialogState();
}

class _AchievementsDialogState extends State<_AchievementsDialog> {
  final SmoothScrollController _scroll = SmoothScrollController();
  late String _tab = _effectiveAchievementStore(widget.game.value);
  bool? _epicSignedIn;

  @override
  void initState() {
    super.initState();
    if (_achievementStores(widget.game.value).contains('Epic')) {
      epicAccount().then((account) {
        if (mounted) setState(() => _epicSignedIn = account != null);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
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
    return Shortcuts(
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
                  final stores = _achievementStores(game);
                  final tabs = <(String, String)>[
                    for (final store in stores) (store, storeLabel(store)),
                    ('Total', 'Total'),
                  ];
                  final currentTab = tabs.any((tab) => tab.$1 == _tab)
                      ? _tab
                      : 'Total';
                  final set = currentTab == 'Total'
                      ? _totalSet(game)
                      : _setForStore(game, currentTab);
                  final items = set?.items ?? const <GameAchievement>[];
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
                                  Text(
                                    'Achievements',
                                    style: gs(24,
                                        weight: 700, color: C.onSurface),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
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
                                return Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: state.hovered
                                        ? C.surfaceContainerHighest
                                        : Colors.transparent,
                                    borderRadius:
                                        BorderRadius.circular(S.full),
                                  ),
                                  child: const SymbolIcon(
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
                                    Text(
                                      '$unlocked / $total',
                                      style: gs(28,
                                          weight: 600,
                                          lineHeight: 1.2,
                                          color: C.onSurface),
                                    ),
                                    const SizedBox(width: 8),
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: Text(
                                        '${percent ?? 0}% complete',
                                        style: gs(14,
                                            color: C.onSurfaceVariant),
                                      ),
                                    ),
                                    const Spacer(),
                                    if (currentTab != 'Total' && multipleStores)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 3),
                                        child: Text(
                                          storeLabel(currentTab),
                                          style: gs(14,
                                              color: C.onSurfaceVariant),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                _AchievementProgress(
                                  value: unlocked,
                                  max: total,
                                ),
                              ] else
                                Text(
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
                      Expanded(
                        child: items.isEmpty
                            ? Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 8, 24, 24),
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: Text(
                                    _emptyMessage(currentTab),
                                    style: gs(15,
                                        lineHeight: 22 / 15,
                                        color: C.onSurfaceVariant),
                                  ),
                                ),
                              )
                            : Scrollbar(
                                controller: _scroll,
                                thumbVisibility: false,
                                radius: const Radius.circular(3),
                                thickness: 5,
                                child: ListView.separated(
                                  controller: _scroll,
                                  padding: const EdgeInsets.fromLTRB(
                                      24, 0, 24, 24),
                                  itemCount: items.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, index) =>
                                      _AchievementRow(
                                    item: items[index],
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
    );
  }
}

class _AchievementRow extends StatelessWidget {
  const _AchievementRow({required this.item, required this.showStore});

  final GameAchievement item;
  final bool showStore;

  @override
  Widget build(BuildContext context) {
    final hasIcon = item.icon != null && item.icon!.isNotEmpty;
    return Container(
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
            child: Container(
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
                      child: Text(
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
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: C.secondaryContainer,
                            borderRadius: BorderRadius.circular(S.full),
                          ),
                          child: Text(
                            storeLabel(item.store),
                            style: gs(11,
                                weight: 500,
                                color: C.onSecondaryContainer),
                          ),
                        ),
                      ),
                    if (item.unlocked)
                      const Padding(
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
                    child: Text(
                      item.description,
                      style: gs(13.33,
                          lineHeight: 1.35, color: C.onSurfaceVariant),
                    ),
                  ),
                if (item.unlocked && item.unlockedAt != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Unlocked ${item.unlockedAt}',
                      style: gs(12, color: C.primary),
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

class _ArtEditorDialog extends StatefulWidget {
  const _ArtEditorDialog({required this.game, required this.save});

  final Game game;
  final SaveGame save;

  @override
  State<_ArtEditorDialog> createState() => _ArtEditorDialogState();
}

class _ArtEditorDialogState extends State<_ArtEditorDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.game.name);
  late final GameArt _art = widget.game.art.copy();
  int _reading = 0;
  bool _saving = false;
  String _error = '';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickImage(String slot) async {
    int request = 0;
    setState(() {
      _reading += 1;
      _error = '';
      request = _reading;
    });
    try {
      final path = await pickImagePath();
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      descriptor.dispose();
      buffer.dispose();
      final lower = path.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
              ? 'image/jpeg'
              : lower.endsWith('.webp')
                  ? 'image/webp'
                  : lower.endsWith('.gif')
                      ? 'image/gif'
                      : lower.endsWith('.bmp')
                          ? 'image/bmp'
                          : 'application/octet-stream';
      final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      if (!mounted) return;
      setState(() {
        _art.set(slot, dataUrl);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'This image could not be opened. Choose another file.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _reading -= 1;
        });
      }
    }
    if (request < 0) return;
  }

  Future<void> _submit() async {
    if (_saving || _reading > 0 || _name.text.trim().isEmpty) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await widget.save(widget.game.copyWith(
        name: _name.text.trim(),
        art: _art,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              'Could not save artwork. Check the available storage and try again.';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nameValid = _name.text.trim().isNotEmpty;
    final canSave = nameValid && !_saving && _reading == 0;
    final busyPicking = _saving || _reading > 0;

    return Dialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 640),
        child: Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  if (!_saving) Navigator.of(context).pop();
                  return null;
                },
              ),
            },
            child: Focus(
              autofocus: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 18),
                    child: Text(
                      'Manage Art',
                      style: gs(24, weight: 700, color: C.onSurface),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Game name',
                                  style: gs(16, color: C.onSurface)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _name,
                                enabled: !_saving,
                                maxLength: 100,
                                style: gs(16, color: C.onSurface),
                                decoration: InputDecoration(
                                  counterText: '',
                                  filled: true,
                                  fillColor: C.surfaceContainerLow,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.outline, width: 1),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.primary, width: 2),
                                  ),
                                  disabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.outlineVariant, width: 1),
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          for (final slot in artSlots)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: _artRow(
                                key: slot.$1,
                                label: slot.$2,
                                size: slot.$3,
                                busyPicking: busyPicking,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: Text(
                        _error,
                        style: gs(16, color: C.error),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Opacity(
                          opacity: _saving ? 0.45 : 1,
                          child: CssButton(
                            label: 'Cancel',
                            kind: CssButtonKind.text,
                            onTap: _saving
                                ? null
                                : () => Navigator.of(context).pop(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Opacity(
                          opacity: canSave ? 1 : 0.45,
                          child: CssButton(
                            label: _saving ? 'Saving…' : 'Save',
                            kind: CssButtonKind.filled,
                            onTap: canSave ? _submit : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  (double, double) _thumbSize(String key) {
    switch (key) {
      case 'cover':
        return (40, 60);
      case 'background':
        return (86, 28);
      case 'icon':
        return (40, 40);
      default:
        return (86, 40);
    }
  }

  Widget _artRow({
    required String key,
    required String label,
    required String size,
    required bool busyPicking,
  }) {
    final (thumbW, thumbH) = _thumbSize(key);
    final value = _art[key];
    final hasArt = value != null && value.isNotEmpty;
    final resetEnabled = hasArt && !busyPicking;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Center(
              child: Container(
                width: thumbW,
                height: thumbH,
                decoration: BoxDecoration(
                  color: C.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(S.s),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasArt
                    ? ArtImage(url: value, fit: BoxFit.contain)
                    : const Center(
                        child: SymbolIcon('image',
                            size: 22, color: C.onSurface),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: gs(16, weight: 700, color: C.onSurface)),
                Text(size,
                    style: gs(13.33, color: C.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CssButton(
            label: 'Change',
            kind: CssButtonKind.tonal,
            onTap: busyPicking ? null : () => _pickImage(key),
            focusable: true,
          ),
          const SizedBox(width: 12),
          Opacity(
            opacity: resetEnabled ? 1 : 0.45,
            child: CssButton(
              label: 'Reset',
              kind: CssButtonKind.text,
              onTap: resetEnabled
                  ? () {
                      setState(() {
                        _art.set(key, null);
                      });
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
